import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'design/glass.dart';

class Desk {
  const Desk({
    required this.canvasTop,
    required this.canvas,
    required this.panel,
    required this.panelSolid,
    required this.panelSubtle,
    required this.panelHover,
    required this.dockBg,
    required this.dockPill,
    required this.popoverBg,
    required this.line,
    required this.lineStrong,
    required this.ink,
    required this.inkSecondary,
    required this.muted,
    required this.subtle,
    required this.accent,
    required this.selection,
    required this.upload,
    required this.good,
    required this.tealLine,
    required this.warn,
    required this.bad,
    required this.brand,
    required this.dotIdleDown,
    required this.dotIdleUp,
    required this.switchOff,
    required this.isDark,
  });

  final Color canvasTop,
      canvas,
      panel,
      panelSolid,
      panelSubtle,
      panelHover,
      dockBg,
      dockPill,
      popoverBg,
      line,
      lineStrong,
      ink,
      inkSecondary,
      muted,
      subtle,
      accent,
      selection,
      upload,
      good,
      tealLine,
      warn,
      bad,
      brand,
      dotIdleDown,
      dotIdleUp,
      switchOff;
  final bool isDark;

  static const radius = 20.0;
  static const radiusSm = 12.0;
  static const gap = 12.0;
  static const group = 16.0;
  static const maxWidth = 1560.0;

  static const tabular = [FontFeature.tabularFigures()];

  static const mono = TextStyle(
    fontFamily: 'Cascadia Mono',
    fontFamilyFallback: ['Consolas', 'KazenloFlags', 'Microsoft YaHei UI'],
    fontSize: 13,
    height: 1.45,
    fontFeatures: tabular,
  );

  static const light = Desk(
    canvasTop: Color(0xffeaedf7),
    canvas: Color(0xfff2f4fa),
    panel: Color(0xe6ffffff), // rgba(255,255,255,0.90)
    panelSolid: Color(0xffffffff),
    panelSubtle: Color(0xfff3f5fa),
    panelHover: Color(0xffeaeef7),
    dockBg: Color(
      0xebffffff,
    ), // crisp frosted glass without GPU BackdropFilter leak
    dockPill: Color(0xffffffff),
    popoverBg: Color(0xf2ffffff),
    line: Color(0x120f172a), // rgba(15,23,42,0.07)
    lineStrong: Color(0x210f172a), // rgba(15,23,42,0.13)
    ink: Color(0xff0f172a),
    inkSecondary: Color(0xff374151),
    muted: Color(0xff526276),
    subtle: Color(0xff59697c),
    accent: Color(0xff116bc4),
    selection: Color(0x17007aff), // rgba(0,122,255,0.09)
    upload: Color(0xfff97316),
    good: Color(0xff087965),
    tealLine: Color(0xff14b8a6),
    warn: Color(0xffd97706),
    bad: Color(0xffdc2626),
    brand: Color(0xff5b5ce6),
    dotIdleDown: Color(0x40007aff),
    dotIdleUp: Color(0x40f97316),
    switchOff: Color(0xffd5dae3),
    isDark: false,
  );

  static const dark = Desk(
    canvasTop: Color(0xff0d111a),
    canvas: Color(0xff0b0e14),
    panel: Color(0xe6141924), // rgba(20,25,36,0.90)
    panelSolid: Color(0xff141924),
    panelSubtle: Color(0xff1a2130),
    panelHover: Color(0xff212a3d),
    dockBg: Color(
      0xeb161c29,
    ), // crisp frosted glass without GPU BackdropFilter leak
    dockPill: Color(0x24ffffff),
    popoverBg: Color(0xf5171d2a),
    line: Color(0x13ffffff), // rgba(255,255,255,0.075)
    lineStrong: Color(0x24ffffff), // rgba(255,255,255,0.14)
    ink: Color(0xffeef2f8),
    inkSecondary: Color(0xffcbd5e1),
    muted: Color(0xff8b97ab),
    subtle: Color(0xff64748b),
    accent: Color(0xff3b9eff),
    selection: Color(0x243b9eff), // rgba(59,158,255,0.14)
    upload: Color(0xfffb923c),
    good: Color(0xff34d399),
    tealLine: Color(0xff2dd4bf),
    warn: Color(0xfff59e0b),
    bad: Color(0xfff87171),
    brand: Color(0xff7c6bff),
    dotIdleDown: Color(0x423b9eff),
    dotIdleUp: Color(0x42fb923c),
    switchOff: Color(0xff334155),
    isDark: true,
  );

  static final ThemeData lightTheme = theme(Brightness.light);
  static final ThemeData darkTheme = theme(Brightness.dark);

  static Desk of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  static ThemeData theme(Brightness brightness) {
    final colors = brightness == Brightness.dark ? dark : light;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: Colors.white,
      primaryContainer: colors.selection,
      onPrimaryContainer: colors.accent,
      secondary: colors.tealLine,
      onSecondary: Colors.white,
      secondaryContainer: colors.panelSubtle,
      onSecondaryContainer: colors.ink,
      tertiary: colors.upload,
      onTertiary: Colors.white,
      error: colors.bad,
      onError: Colors.white,
      surface: colors.panelSolid,
      onSurface: colors.ink,
      surfaceContainerLowest: colors.canvas,
      surfaceContainerLow: colors.panelSubtle,
      surfaceContainer: colors.panelSolid,
      surfaceContainerHigh: colors.panelHover,
      surfaceContainerHighest: colors.panelSubtle,
      onSurfaceVariant: colors.muted,
      outline: colors.lineStrong,
      outlineVariant: colors.line,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: colors.ink,
      onInverseSurface: colors.panelSolid,
      inversePrimary: colors.accent,
    );

    final pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(999),
    );
    final fieldShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );

    WidgetStateProperty<Color?> overlay(Color color) =>
        WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return color.withValues(alpha: 0.14);
          }
          if (states.contains(WidgetState.focused)) {
            return color.withValues(alpha: 0.12);
          }
          if (states.contains(WidgetState.hovered)) {
            return color.withValues(alpha: 0.07);
          }
          return null;
        });

    final baseButton = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(36, 34)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      ),
      shape: WidgetStatePropertyAll(pillShape),
      elevation: const WidgetStatePropertyAll(0),
      overlayColor: overlay(colors.ink),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.canvas,
      canvasColor: colors.panelSolid,
      cardColor: colors.panelSolid,
      fontFamily: Platform.isWindows ? 'Segoe UI' : null,
      fontFamilyFallback: Platform.isWindows
          ? const ['KazenloFlags', 'Microsoft YaHei UI', 'Segoe UI Emoji']
          : const ['Noto Color Emoji', 'Roboto', 'Noto Sans CJK SC'],
      focusColor: colors.accent.withValues(alpha: 0.18),
      hoverColor: colors.panelHover,
      splashFactory: NoSplash.splashFactory,
      filledButtonTheme: FilledButtonThemeData(
        style: baseButton.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.panelSubtle
                : colors.accent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.subtle
                : Colors.white,
          ),
          overlayColor: overlay(Colors.white),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: baseButton.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered)
                ? colors.panelHover
                : colors.panelSolid,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.subtle
                : colors.ink,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.focused)
                  ? colors.accent
                  : states.contains(WidgetState.hovered)
                  ? colors.lineStrong
                  : colors.line,
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: baseButton.copyWith(
          shape: WidgetStatePropertyAll(fieldShape),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.subtle
                : colors.inkSecondary,
          ),
          overlayColor: overlay(colors.ink),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(34, 34)),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
          shape: WidgetStatePropertyAll(pillShape),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.subtle
                : colors.inkSecondary,
          ),
          overlayColor: overlay(colors.ink),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.panelSolid
                : colors.panelSubtle,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? colors.ink
                : colors.muted,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: colors.line)),
          shape: WidgetStatePropertyAll(fieldShape),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? colors.good
              : colors.switchOff,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackOutlineWidth: const WidgetStatePropertyAll(0),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.panelSubtle,
        isDense: true,
        labelStyle: TextStyle(color: colors.muted, fontSize: 12.5),
        hintStyle: TextStyle(color: colors.subtle, fontSize: 12.5),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.accent, width: 1.4),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.line),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.panelSolid,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: colors.lineStrong),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.popoverBg,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: colors.lineStrong),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: colors.ink,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(color: colors.panelSolid, fontSize: 11.5),
      ),
      dividerTheme: DividerThemeData(
        color: colors.line,
        thickness: 1,
        space: 1,
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: colors.ink,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        titleMedium: TextStyle(
          color: colors.inkSecondary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(
          color: colors.ink,
          fontSize: 13,
          height: 1.45,
          fontFeatures: tabular,
        ),
        labelLarge: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: colors.ink,
        ),
        bodySmall: TextStyle(
          color: colors.muted,
          fontSize: 12,
          height: 1.42,
          fontFeatures: tabular,
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {TargetPlatform.windows: _InstantTransitions()},
      ),
    );
  }
}

class _InstantTransitions extends PageTransitionsBuilder {
  const _InstantTransitions();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

/// Restrained native Liquid-Glass surface card: 20px radius, 1px hairline border,
/// soft shadow without per-card BackdropFilter texture overhead.
class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    this.borderRadius,
    this.borderColor,
    this.fillColor,
    this.subtle = false,
    super.key,
  });

  final Widget child;
  final double? borderRadius;
  final Color? borderColor;
  final Color? fillColor;
  final bool subtle;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final r = borderRadius ?? (subtle ? 13.0 : Desk.radius);
    final bg = fillColor ?? (subtle ? colors.panelSubtle : colors.panel);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: subtle || fillColor != null ? bg : null,
        gradient: subtle || fillColor != null
            ? null
            : GlassTokens.frost(colors.isDark),
        borderRadius: BorderRadius.circular(r),
        border: Border.all(
          color:
              borderColor ??
              (subtle || fillColor != null
                  ? colors.line
                  : GlassTokens.edge(colors.isDark)),
        ),
        boxShadow: subtle
            ? null
            : colors.isDark
            ? const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 12,
                  offset: Offset(0, 2),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x080f172a),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
                BoxShadow(
                  color: Color(0x090f172a),
                  blurRadius: 20,
                  offset: Offset(0, 6),
                ),
              ],
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(r), child: child),
    );
  }
}

/// Compact native chip badge (e.g. IPv4 / Wintun / TCP / exit code).
class BadgeChip extends StatelessWidget {
  const BadgeChip(
    this.label, {
    this.color,
    this.background,
    this.borderColor,
    this.mono = true,
    super.key,
  });

  final String label;
  final Color? color;
  final Color? background;
  final Color? borderColor;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: background ?? colors.panelSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor ?? colors.line),
      ),
      child: Text(
        label,
        style: (mono ? Desk.mono : const TextStyle()).copyWith(
          fontSize: 10.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: color ?? colors.muted,
        ),
      ),
    );
  }
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(label, style: Theme.of(context).textTheme.headlineMedium),
  );
}
