import 'dart:async';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/icons/glyph.dart' as prism_glyph;
import 'package:prism_ui/prism_ui.dart' as prism;

import 'android_bridge.dart';
import 'editor_draft.dart';
import 'app_model.dart';
import 'config_page.dart';
import 'connections_page.dart';
import 'core_process.dart';
import 'kazenlo_glyphs.dart';
import 'logs_page.dart';
import 'overview.dart';
import 'proxies_page.dart';
import 'rules_page.dart';
import 'settings_page.dart';
import 'design/glass.dart';
import 'theme.dart';
import 'tools_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    EditorDraft.install();
  }
  // Cap Flutter's raster image cache to 8 MB (default 100 MB) for lean RAM.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 8 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 50;
  try {
    final model = await AppModel.load();
    runApp(Kazenlo(model));
    final session = model.autoStartOnLaunch();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (Platform.isAndroid) {
        await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      }
      model.startUpdates();
      await session;
      if (Platform.isAndroid) {
        await WidgetsBinding.instance.endOfFrame;
        await const MethodChannel('com.kazenlo.app/platform').invokeMethod<void>('ready');
      }
    });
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
  overview('概览', Icons.grid_view_rounded, KazenloGlyphs.overview),
  proxies('代理', Icons.public_rounded, KazenloGlyphs.proxies),
  config('配置', Icons.layers_outlined, KazenloGlyphs.config),
  tools('工具', Icons.work_outline_rounded, KazenloGlyphs.tools),
  rules('规则', Icons.alt_route_rounded, KazenloGlyphs.rules),
  connections('连接', Icons.show_chart_rounded, KazenloGlyphs.connections),
  logs('日志', Icons.terminal_rounded, KazenloGlyphs.logs),
  settings('设置', Icons.tune_rounded, KazenloGlyphs.settings);

  const Destination(this.label, this.icon, this.glyph);
  final String label;
  final IconData icon;
  final prism_glyph.Glyph glyph;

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
  final _schemes = <bool, prism.ColorScheme>{};
  final _budget = GlassBudget();
  bool _lowRam = false;
  bool _canSampleBackdrop = !Platform.isAndroid;
  void _timings(List<FrameTiming> frames) {
    if (!mounted || Platform.isWindows || widget.model.glassMode != GlassMode.auto) return;
    final hz = View.of(context).display.refreshRate;
    final old = _budget.level;
    for (final frame in frames) {
      _budget.sample(frame.buildDuration > frame.rasterDuration ?
        frame.buildDuration.inMicroseconds : frame.rasterDuration.inMicroseconds, hz);
    }
    if (old != _budget.level) setState(() {});
  }

  @override
  void didHaveMemoryPressure() {
    widget.model.trimMemory();
    setState(_budget.pressure);
  }

  Future<void> _readDevice() async {
    try {
      final low = await AndroidBridge.lowRam();
      _lowRam = low;
    } catch (_) {}
    // Present the real, interactive home before allocating capture surfaces.
    // Sampling the system splash during the first swap can stall software GPUs.
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (mounted) setState(() => _canSampleBackdrop = true);
  }


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addTimingsCallback(_timings);
    if (Platform.isAndroid) unawaited(_readDevice());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeTimingsCallback(_timings);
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
      widget.model.telemetryVisible = !Platform.isWindows ||
          (value != Destination.config && value != Destination.settings);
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

          final prismScheme = _schemes[isDark] ??= prism.ColorScheme.fromSeed(
            seedColor: colors.accent,
            brightness: isDark ? Brightness.dark : Brightness.light,
          ).copyWith(
            primary: colors.accent,
            secondary: colors.accent,
            surface: colors.canvas,
            surfaceContainerLowest: colors.canvas,
            surfaceContainerLow: isDark
                ? const Color(0xFF101520)
                : const Color(0xFFF7F9FD),
            surfaceContainer: colors.panelSolid,
            surfaceContainerHigh: colors.panelSubtle,
            surfaceContainerHighest: colors.panelHover,
            onSurface: colors.ink,
            onSurfaceVariant: colors.muted,
            outline: colors.lineStrong,
            outlineVariant: colors.line,
          );
          final prismTheme = prism.ThemeData(
            colorScheme: prismScheme,
            scaffoldBackgroundColor: colors.canvas,
          );
          final selectedIndex = dockItems
              .indexOf(effectiveDest)
              .clamp(0, dockItems.length - 1);
          // Avoid full-window backdrop capture and page-sized transition layers
          // in the Windows automatic preset, especially on high-DPI displays.
          final still = !_canSampleBackdrop ||
              (Platform.isWindows && widget.model.glassMode == GlassMode.auto);
          final mode = still ? GlassMode.still : _budget.resolve(widget.model.glassMode,
            lowRam: _lowRam, reduceMotion: MediaQuery.disableAnimationsOf(context));
          final glassEnabled = mode != GlassMode.still;

          Widget backdrop({required Widget child}) {
            if (Platform.isWindows && !glassEnabled) return child;
            return prism.LiquidGlassHost(enabled: glassEnabled, child: child);
          }

          return prism.Theme(
            data: prismTheme,
            child: prism.ViewScope(
              size: constraints.biggest,
              isMobile: useMobileDock,
              child: prism.LiquidGlassScope(
                enabled: glassEnabled,
                quality: mode == GlassMode.ultra ? prism.LiquidGlassQuality.ultra : prism.LiquidGlassQuality.standard,
                child: backdrop(
                  child: GlassScene(mode: mode, child: DecoratedBox(
                    decoration: Platform.isWindows && !glassEnabled
                        ? BoxDecoration(color: colors.canvas)
                        : BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [colors.canvasTop, colors.canvas, colors.canvas],
                        stops: const [0.0, 0.28, 1.0],
                      ),
                    ),
                    child: CustomPaint(painter: Platform.isWindows ? null : Aurora(isDark), child: FocusTraversalGroup(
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
                                          width: 34,
                                          height: 34,
                                          decoration: BoxDecoration(
                                            gradient: GlassTokens.frost(colors.isDark),
                                            borderRadius:
                                                BorderRadius.circular(11),
                                            border: Border.all(
                                              color: colors.line,
                                            ),
                                            boxShadow: isDark
                                                ? null
                                                : const [
                                                    BoxShadow(
                                                      color: Color(0x0d0f172a),
                                                      blurRadius: 4,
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
                                              letterSpacing: -0.45,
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
                                          glass: glassEnabled,
                                          prismScheme: prismScheme,
                                          onPressed: () => unawaited(
                                            widget.model.setPrivacyMode(
                                              !widget.model.privacyMode,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        _HeaderIconBtn(
                                          tooltip: isDark
                                              ? '切换浅色外观'
                                              : '切换深色外观',
                                          icon: isDark
                                              ? Icons.light_mode_outlined
                                              : Icons.dark_mode_outlined,
                                          glass: glassEnabled,
                                          prismScheme: prismScheme,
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
                                          glass: glassEnabled,
                                          prismScheme: prismScheme,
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
                              // Main fluid full-bleed workspace: content scrolls
                              // directly underneath FlClash's real GLSL Liquid Glass dock.
                              Expanded(
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: Desk.maxWidth,
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        inset,
                                        4,
                                        inset,
                                        0,
                                      ),
                                      child: Platform.isWindows
                                          ? KeyedSubtree(key: ValueKey(effectiveDest), child: content)
                                          : AnimatedSwitcher(
                                        duration: MediaQuery.disableAnimationsOf(context)
                                            ? Duration.zero
                                            : const Duration(milliseconds: 220),
                                        switchInCurve: Curves.easeOutCubic,
                                        switchOutCurve: Curves.easeInCubic,
                                        transitionBuilder: (child, anim) =>
                                            FadeTransition(
                                              opacity: anim,
                                              child: SlideTransition(
                                                position: Tween<Offset>(
                                                  begin: const Offset(0, 0.018),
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
                          // FlClash's REAL GLSL Liquid Glass NavigationDock
                          // (prism_ui: liquid_glass.frag refraction + dispersion + jelly lens)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: prism.NavigationDock(
                              destinations: [
                                for (final page in dockItems)
                                  prism.NavigationDockDestination(
                                    glyph: page.glyph,
                                    label: page.label,
                                  ),
                              ],
                              selectedIndex: selectedIndex,
                              onSelected: (index) {
                                if (index >= 0 && index < dockItems.length) {
                                  visit(dockItems[index]);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    )),
                  )),
                ),
              ),
            ),
          );
        },
      ),
      ),
    );
  }
}

class _HeaderIconBtn extends StatefulWidget {
  const _HeaderIconBtn({
    required this.tooltip,
    required this.icon,
    required this.glass,
    required this.prismScheme,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool glass;
  final prism.ColorScheme prismScheme;
  final VoidCallback? onPressed;

  @override
  State<_HeaderIconBtn> createState() => _HeaderIconBtnState();
}

class _HeaderIconBtnState extends State<_HeaderIconBtn> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final iconWidget = SizedBox(
      width: 36,
      height: 36,
      child: Center(
        child: Icon(
          widget.icon,
          size: 17,
          color: widget.onPressed == null
              ? colors.subtle
              : colors.inkSecondary,
        ),
      ),
    );

    final surface = widget.glass
        ? prism.LiquidGlass(
            style: prism.LiquidGlassStyle.regular(widget.prismScheme),
            shadows: prism.dockShadows(widget.prismScheme),
            pressed: _pressed,
            child: iconWidget,
          )
        : Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: GlassTokens.frost(colors.isDark),
              shape: BoxShape.circle,
              border: Border.all(color: colors.line),
            ),
            child: iconWidget,
          );

    return Tooltip(
      message: widget.tooltip,
      child: prism.ElasticPress(
        enabled: widget.onPressed != null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.onPressed == null
              ? null
              : (_) => setState(() => _pressed = true),
          onTapUp: widget.onPressed == null
              ? null
              : (_) => setState(() => _pressed = false),
          onTapCancel: () {
            if (_pressed) setState(() => _pressed = false);
          },
          onTap: widget.onPressed,
          child: surface,
        ),
      ),
    );
  }
}

class _StatusCapsule extends StatefulWidget {
  const _StatusCapsule({
    required this.dotColor,
    required this.label,
    required this.busy,
    required this.glass,
    required this.prismScheme,
    required this.tooltip,
    required this.onTap,
  });

  final Color dotColor;
  final String label;
  final bool busy;
  final bool glass;
  final prism.ColorScheme prismScheme;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_StatusCapsule> createState() => _StatusCapsuleState();
}

class _StatusCapsuleState extends State<_StatusCapsule> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final inner = Padding(
      padding: const EdgeInsets.fromLTRB(12, 7, 14, 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: widget.dotColor,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: widget.dotColor.withValues(alpha: 0.45),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          Text(
            widget.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: widget.busy ? colors.muted : colors.ink,
            ),
          ),
        ],
      ),
    );

    final surface = widget.glass
        ? prism.LiquidGlass(
            style: prism.LiquidGlassStyle.regular(widget.prismScheme),
            shadows: prism.dockShadows(widget.prismScheme),
            pressed: _pressed,
            child: inner,
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              gradient: GlassTokens.frost(colors.isDark),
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
            child: inner,
          );

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: '${widget.label}，${widget.tooltip}',
        child: prism.ElasticPress(
          enabled: widget.onTap != null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.onTap == null
                ? null
                : (_) => setState(() => _pressed = true),
            onTapUp: widget.onTap == null
                ? null
                : (_) => setState(() => _pressed = false),
            onTapCancel: () {
              if (_pressed) setState(() => _pressed = false);
            },
            onTap: widget.onTap,
            child: surface,
          ),
        ),
      ),
    );
  }
}
