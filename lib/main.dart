import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model.dart';
import 'config_page.dart';
import 'connections_page.dart';
import 'core_process.dart';
import 'logs_page.dart';
import 'overview.dart';
import 'proxies_page.dart';
import 'rules_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'tools_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  // Cap Flutter's raster image cache to 8 MB (default 100 MB) for lean RAM.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 8 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 50;
  try {
    final model = await AppModel.load();
    runApp(Kazenlo(model));
    model.startUpdates();
    unawaited(model.autoStartOnLaunch());
  } catch (error) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Desk.lightTheme,
        darkTheme: Desk.darkTheme,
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
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: model.themeNotifier,
    builder: (context, themeMode, _) => MaterialApp(
      title: 'Kazenlo',
      debugShowCheckedModeBanner: false,
      theme: Desk.lightTheme,
      darkTheme: Desk.darkTheme,
      themeMode: themeMode,
      themeAnimationDuration: Duration.zero,
      home: Shell(model),
    ),
  );
}

enum Destination {
  overview('概览', Icons.grid_view_rounded),
  proxies('代理', Icons.public_rounded),
  config('配置', Icons.layers_outlined),
  tools('工具', Icons.bar_chart_rounded),
  rules('规则', Icons.alt_route_rounded),
  connections('连接', Icons.show_chart_rounded),
  logs('日志', Icons.terminal_rounded),
  settings('设置', Icons.tune_rounded);

  const Destination(this.label, this.icon);
  final String label;
  final IconData icon;

  static const mobileItems = [
    Destination.overview,
    Destination.proxies,
    Destination.config,
    Destination.tools,
    Destination.settings,
  ];
}

class Shell extends StatefulWidget {
  const Shell(this.model, {super.key});
  final AppModel model;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  Destination destination = Destination.overview;
  ToolTab toolTab = ToolTab.stats;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final hidden =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused;
    widget.model.setPollingPaused(hidden);
    if (hidden) {
      widget.model.trimMemory();
    }
  }

  void visit(Destination value) {
    setState(() {
      if (Platform.isAndroid) {
        if (value == Destination.connections) {
          toolTab = ToolTab.connections;
          destination = Destination.tools;
          return;
        }
        if (value == Destination.rules) {
          toolTab = ToolTab.rules;
          destination = Destination.tools;
          return;
        }
        if (value == Destination.logs) {
          toolTab = ToolTab.logs;
          destination = Destination.tools;
          return;
        }
      }
      destination = value;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) => _buildShell(context),
  );

  Widget _buildShell(BuildContext context) {
    final colors = Desk.of(context);
    final isDark = colors.isDark;
    final core = widget.model.core;
    final hasError =
        core.phase == CorePhase.failed || widget.model.applyFailure != null;

    final statusColor = switch (core.phase) {
      CorePhase.running => colors.good,
      CorePhase.starting || CorePhase.stopping => colors.warn,
      CorePhase.failed => colors.bad,
      CorePhase.stopped => colors.subtle,
    };
    final statusLabel = switch (core.phase) {
      CorePhase.running => '运行中',
      CorePhase.starting => '启动中',
      CorePhase.stopping => '停止中',
      CorePhase.failed => '异常',
      CorePhase.stopped => '已停止',
    };

    final mediaPad = MediaQuery.paddingOf(context);
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        extendBody: true,
        extendBodyBehindAppBar: true,
        body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 780;
          final compact =
              constraints.maxWidth < 460 ||
              MediaQuery.textScalerOf(context).scale(14) > 19;
          final inset = wide
              ? 24.0
              : compact
              ? 12.0
              : 18.0;

          final useMobileDock = Platform.isAndroid || constraints.maxWidth < 680;
          final dockItems = useMobileDock
              ? Destination.mobileItems
              : Destination.values;
          final effectiveDest = useMobileDock && !dockItems.contains(destination)
              ? Destination.tools
              : destination;

          final content = switch (effectiveDest) {
            Destination.overview => Overview(widget.model, visit),
            Destination.proxies => ProxiesPage(widget.model, visit),
            Destination.config => ConfigPage(widget.model, visit),
            Destination.tools => ToolsPage(
              widget.model,
              activeTab: toolTab,
              hasLogError: hasError,
              onSelectTab: (tab) => setState(() => toolTab = tab),
            ),
            Destination.rules => RulesPage(widget.model),
            Destination.connections => ConnectionsPage(widget.model),
            Destination.logs => LogsPage(widget.model, active: true),
            Destination.settings => SettingsPage(widget.model),
          };

          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [colors.canvasTop, colors.canvas, colors.canvas],
                stops: const [0.0, 0.28, 1.0],
              ),
            ),
            child: FocusTraversalGroup(
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Edge-to-edge native top bar with status bar inset
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: Desk.maxWidth,
                          ),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              inset,
                              mediaPad.top + (compact ? 10 : 16),
                              inset,
                              compact ? 8 : 12,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: colors.panelSolid,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: colors.line),
                                    boxShadow: isDark
                                        ? null
                                        : const [
                                            BoxShadow(
                                              color: Color(0x0d0f172a),
                                              blurRadius: 2,
                                              offset: Offset(0, 1),
                                            ),
                                          ],
                                  ),
                                  alignment: Alignment.center,
                                  child: Image.asset(
                                    'assets/app_icon.png',
                                    width: 20,
                                    height: 20,
                                    filterQuality: FilterQuality.high,
                                  ),
                                ),
                                if (constraints.maxWidth > 290) ...[
                                  const SizedBox(width: 10),
                                  Text(
                                    'Kazenlo',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      color: colors.ink,
                                      letterSpacing: -0.4,
                                      height: 1.0,
                                    ),
                                  ),
                                ],
                                const Spacer(),
                                _HeaderIconBtn(
                                  tooltip: widget.model.privacyMode
                                      ? '关闭隐私打码'
                                      : '开启隐私打码',
                                  icon: widget.model.privacyMode
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  onPressed: () => unawaited(
                                    widget.model.setPrivacyMode(
                                      !widget.model.privacyMode,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _HeaderIconBtn(
                                  tooltip: isDark ? '切换浅色外观' : '切换深色外观',
                                  icon: isDark
                                      ? Icons.light_mode_outlined
                                      : Icons.dark_mode_outlined,
                                  onPressed: () => unawaited(
                                    widget.model.setTheme(
                                      isDark
                                          ? ThemeMode.light
                                          : ThemeMode.dark,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _StatusCapsule(
                                  dotColor: statusColor,
                                  label: statusLabel,
                                  busy: widget.model.busy,
                                  tooltip: core.hasProcess
                                      ? '点击停止 AvenRoute 内核'
                                      : '点击启动 AvenRoute 内核',
                                  onTap: widget.model.busy
                                      ? null
                                      : widget.model.toggleCore,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Main fluid top-aligned workspace (no vertical centering void)
                      Expanded(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: Desk.maxWidth,
                            ),
                            child: Padding(
                              // Fullscreen unified flow: content scrolls cleanly UNDER
                              // the floating Liquid Glass dock (no hard rectangular gap).
                              padding: EdgeInsets.fromLTRB(inset, 4, inset, 0),
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 240),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                      opacity: anim,
                                      child: SlideTransition(
                                        position: Tween<Offset>(
                                          begin: const Offset(0, 0.025),
                                          end: Offset.zero,
                                        ).animate(anim),
                                        child: child,
                                      ),
                                    ),
                                child: KeyedSubtree(
                                  key: ValueKey(effectiveDest),
                                  child: content,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  // Floating True Liquid Glass Bottom Dock (no RepaintBoundary blocking BackdropFilter)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: mediaPad.bottom + 14,
                    child: Center(
                      child: _LiquidGlassDock(
                        items: dockItems,
                        current: effectiveDest,
                        hasLogError: hasError,
                        useBlur: widget.model.liquidGlassBlur,
                        maxWidth: constraints.maxWidth - 32,
                        onSelect: visit,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
      ),
    );
  }
}

class _HeaderIconBtn extends StatelessWidget {
  const _HeaderIconBtn({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: colors.panelSolid,
        shape: CircleBorder(side: BorderSide(color: colors.line)),
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          hoverColor: colors.panelHover,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(
              icon,
              size: 17,
              color: onPressed == null ? colors.subtle : colors.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusCapsule extends StatelessWidget {
  const _StatusCapsule({
    required this.dotColor,
    required this.label,
    required this.busy,
    required this.tooltip,
    required this.onTap,
  });

  final Color dotColor;
  final String label;
  final bool busy;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: '$label，$tooltip',
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.panelSolid,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.line),
            boxShadow: colors.isDark
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x0d0f172a),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(999),
              hoverColor: colors.panelHover,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 6, 14, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: busy ? colors.muted : colors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassDock extends StatelessWidget {
  const _LiquidGlassDock({
    required this.items,
    required this.current,
    required this.hasLogError,
    required this.useBlur,
    required this.maxWidth,
    required this.onSelect,
  });

  final List<Destination> items;
  final Destination current;
  final bool hasLogError;
  final bool useBlur;
  final double maxWidth;
  final void Function(Destination) onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(10.5) / 10.5;
    final desiredSlot = 62.0 * textScale.clamp(1.0, 1.35);
    final desiredWidth = items.length * desiredSlot + 10;
    final minSlot = 48.0 * textScale.clamp(1.0, 1.25);
    final minContentWidth = items.length * minSlot;
    final dockWidth = desiredWidth.clamp(0.0, maxWidth);
    final innerWidth = (dockWidth - 10).clamp(0.0, double.infinity);
    final scrollable = innerWidth < minContentWidth;
    final contentWidth = scrollable ? minContentWidth : innerWidth;
    final slotWidth = contentWidth / items.length;
    final dockHeight = (46.0 + (textScale - 1.0) * 14.0).clamp(46.0, 62.0);
    final activeIdx = items.indexOf(current).clamp(0, items.length - 1);
    final alignX = items.length > 1
        ? -1.0 + 2.0 * activeIdx / (items.length - 1)
        : 0.0;

    final stackContent = SizedBox(
      width: contentWidth,
      height: dockHeight,
      child: Stack(
        children: [
          // Spring-sliding Liquid Glass active droplet pill
          AnimatedAlign(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutBack,
            alignment: Alignment(alignX, 0),
            child: Container(
              width: slotWidth,
              height: dockHeight,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: colors.isDark
                      ? [
                          Colors.white.withValues(alpha: 0.22),
                          Colors.white.withValues(alpha: 0.10),
                        ]
                      : [
                          const Color(0xFFE6F0FF).withValues(alpha: 0.88),
                          const Color(0xFFDCEAFF).withValues(alpha: 0.72),
                        ],
                ),
                border: Border.all(
                  color: colors.isDark
                      ? Colors.white.withValues(alpha: 0.30)
                      : Colors.white.withValues(alpha: 0.95),
                  width: 1.0,
                ),
                boxShadow: colors.isDark
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: colors.accent.withValues(alpha: 0.14),
                          blurRadius: 12,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
            ),
          ),
          Row(
            children: [
              for (final page in items)
                Expanded(
                  child: _DockTab(
                    label: page.label,
                    icon: page.icon,
                    selected: page == current,
                    showErrorDot:
                        (page == Destination.logs || page == Destination.tools) &&
                        hasLogError,
                    onTap: () => onSelect(page),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    // True crystal-clear Liquid Glass: low-opacity glass tint so underlying icons,
    // flags, and cards visibly blur and refract right through the floating capsule.
    final dockBody = Container(
      width: dockWidth,
      height: dockHeight + 12,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors.isDark
              ? [
                  Colors.white.withValues(alpha: useBlur ? 0.14 : 0.18),
                  Color.fromRGBO(18, 24, 36, useBlur ? 0.34 : 0.86),
                  Colors.white.withValues(alpha: useBlur ? 0.06 : 0.08),
                ]
              : [
                  Colors.white.withValues(alpha: useBlur ? 0.62 : 0.94),
                  Colors.white.withValues(alpha: useBlur ? 0.42 : 0.88),
                  const Color(0xFFEAF1FB).withValues(alpha: useBlur ? 0.48 : 0.92),
                ],
        ),
        border: Border.all(
          color: colors.isDark
              ? Colors.white.withValues(alpha: 0.24)
              : Colors.white.withValues(alpha: 0.92),
          width: 1.2,
        ),
      ),
      child: scrollable
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: stackContent,
            )
          : stackContent,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        boxShadow: colors.isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 28,
                  spreadRadius: -2,
                  offset: const Offset(0, 12),
                ),
                BoxShadow(
                  color: Colors.white.withValues(alpha: 0.06),
                  blurRadius: 1,
                  spreadRadius: 0.5,
                  offset: const Offset(0, -0.5),
                ),
              ]
            : [
                BoxShadow(
                  color: const Color(0x220f172a),
                  blurRadius: 28,
                  spreadRadius: -4,
                  offset: const Offset(0, 12),
                ),
                const BoxShadow(
                  color: Color(0x0d0f172a),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: useBlur
            ? BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: dockBody,
              )
            : dockBody,
      ),
    );
  }
}

class _DockTab extends StatelessWidget {
  const _DockTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.showErrorDot,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool showErrorDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final fg = selected ? colors.accent : colors.muted;
    return Tooltip(
      message: label,
      child: Semantics(
        selected: selected,
        label: label,
        button: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            hoverColor: Colors.transparent,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: fg),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        color: fg,
                      ),
                    ),
                  ],
                ),
                if (showErrorDot)
                  Positioned(
                    top: 5,
                    right: 12,
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.bad,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
