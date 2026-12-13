import 'package:material_ui/material_ui.dart';

class Desk {
  const Desk(
    this.canvas,
    this.rail,
    this.panel,
    this.ink,
    this.muted,
    this.line,
    this.accent,
    this.selection,
    this.good,
    this.warn,
    this.bad,
  );

  final Color canvas,
      rail,
      panel,
      ink,
      muted,
      line,
      accent,
      selection,
      good,
      warn,
      bad;

  /// User-locked design spec: 22px corner radius, liquid glass surface, #7c5cff accent.
  static const radius = 22.0;
  static const radiusSm = 14.0;
  static const gap = 12.0;
  static const group = 24.0;
  static const mono = TextStyle(
    fontFamily: 'Cascadia Mono',
    fontFamilyFallback: ['Consolas', 'Microsoft YaHei UI'],
    fontSize: 13.5,
    height: 1.45,
  );

  static const dark = Desk(
    Color(0xff0b0e14),
    Color(0xff101520),
    Color(0xb8161c28),
    Color(0xffeef2f8),
    Color(0xff94a3b8),
    Color(0x1fffffff),
    Color(0xff7c5cff),
    Color(0x2e7c5cff),
    Color(0xff2dd4bf),
    Color(0xfff59e0b),
    Color(0xfff43f5e),
  );

  static const light = Desk(
    Color(0xfff3f5fa),
    Color(0xffe9eef7),
    Color(0xd4ffffff),
    Color(0xff111827),
    Color(0xff526077),
    Color(0x1f0f172a),
    Color(0xff6d4aff),
    Color(0x1f6d4aff),
    Color(0xff0d9488),
    Color(0xffd97706),
    Color(0xffe11d48),
  );

  static final ThemeData lightTheme = theme(Brightness.light);
  static final ThemeData darkTheme = theme(Brightness.dark);

  static Desk of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  static ThemeData theme(Brightness brightness) {
    final colors = brightness == Brightness.dark ? dark : light;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xff7c5cff),
          brightness: brightness,
        ).copyWith(
          primary: colors.accent,
          surface: colors.panel,
          onSurface: colors.ink,
          onSurfaceVariant: colors.muted,
          outline: colors.line,
          error: colors.bad,
        );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusSm),
    );
    WidgetStateProperty<Color?> overlay(Color color) =>
        WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return color.withValues(alpha: .22);
          }
          if (states.contains(WidgetState.focused)) {
            return color.withValues(alpha: .20);
          }
          if (states.contains(WidgetState.hovered)) {
            return color.withValues(alpha: .10);
          }
          return null;
        });
    final button = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(40, 38)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
      shape: WidgetStatePropertyAll(shape),
      overlayColor: overlay(colors.accent),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontWeight: FontWeight.w600),
      ),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.canvas,
      fontFamily: 'Segoe UI',
      fontFamilyFallback: const ['Microsoft YaHei UI', 'Microsoft YaHei'],
      focusColor: colors.accent.withValues(alpha: .25),
      hoverColor: colors.accent.withValues(alpha: .10),
      filledButtonTheme: FilledButtonThemeData(
        style: button.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.line
                : colors.accent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? colors.muted
                : Colors.white,
          ),
          overlayColor: overlay(Colors.white),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: button.copyWith(
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.focused)
                  ? colors.accent
                  : colors.line,
              width: states.contains(WidgetState.focused) ? 2 : 1,
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: button),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(36, 36)),
          shape: WidgetStatePropertyAll(shape),
          overlayColor: overlay(colors.accent),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : colors.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? colors.accent
              : colors.line.withValues(alpha: 0.35),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.canvas.withValues(alpha: 0.65),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 13,
          vertical: 12,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: colors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
          borderSide: BorderSide(color: colors.accent, width: 1.8),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusSm),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.line,
        thickness: 1,
        space: 1,
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: colors.ink,
          fontSize: 26,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleMedium: TextStyle(
          color: colors.ink,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(color: colors.ink, fontSize: 13.5, height: 1.45),
        labelLarge: TextStyle(fontSize: 13.5, color: colors.ink),
        bodySmall: TextStyle(color: colors.muted, fontSize: 12.5, height: 1.42),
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

/// Zero-saveLayer Liquid-Glass container with 22px rounded corners.
/// Avoids per-card BackdropFilter offscreen textures (~350 MB RAM saved on desktop)
/// while preserving the frosted glass sheen via a subtle specular gradient + border.
class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    this.borderRadius,
    this.borderColor,
    this.fillColor,
    super.key,
  });

  final Widget child;
  final double? borderRadius;
  final Color? borderColor;
  final Color? fillColor;

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final r = borderRadius ?? Desk.radius;
    final base = fillColor ?? colors.panel;
    return ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fillColor,
          gradient: fillColor == null
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [
                          Color.lerp(base, const Color(0xffffffff), 0.045)!,
                          base,
                        ]
                      : [
                          base,
                          Color.lerp(base, const Color(0xff0f172a), 0.025)!,
                        ],
                )
              : null,
          borderRadius: BorderRadius.circular(r),
          border: Border.all(color: borderColor ?? colors.line),
        ),
        child: child,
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
