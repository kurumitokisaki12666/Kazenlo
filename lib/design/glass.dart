import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

enum GlassMode {
  auto('自动'),
  ultra('极致'),
  balanced('均衡'),
  light('轻量'),
  still('静态');

  const GlassMode(this.label);
  final String label;
}

/// A window counts rendered frames, not elapsed idle time. Recovery is slower
/// than shedding work so a scrolling list cannot oscillate between profiles.
class GlassBudget {
  int _frames = 0, _misses = 0, _stable = 0;
  GlassMode level = GlassMode.balanced;

  void pressure() {
    level = GlassMode.still;
    _stable = _frames = _misses = 0;
  }

  bool sample(int micros, double hz) {
    if (micros > 1000000 / hz.clamp(30, 144)) _misses++;
    if (++_frames < 90) return false;
    final old = level;
    if (_misses >= 12) {
      level =
          GlassMode.values[math.min(level.index + 1, GlassMode.still.index)];
      _stable = 0;
    } else if (_misses <= 2) {
      if (++_stable >= 5) {
        level =
            GlassMode.values[math.max(level.index - 1, GlassMode.ultra.index)];
        _stable = 0;
      }
    } else {
      _stable = 0;
    }
    _frames = _misses = 0;
    return old != level;
  }

  GlassMode resolve(
    GlassMode mode, {
    required bool lowRam,
    required bool reduceMotion,
  }) {
    if (mode != GlassMode.auto) return mode;
    if (reduceMotion) return GlassMode.still;
    if (lowRam && level.index < GlassMode.light.index) return GlassMode.light;
    return level;
  }
}

abstract final class GlassTokens {
  static const blue = Color(0xff427eb9);
  static const mist = Color(0xff8bb5d4);
  static const mint = Color(0xff41ab9e);
  static const groupRadius = 18.0;
  // A single shared backdrop supplies the color. Scrolling rows only paint a tint.
  static final _frost = [_makeFrost(false), _makeFrost(true)];
  static LinearGradient frost(bool dark) => _frost[dark ? 1 : 0];
  static LinearGradient _makeFrost(bool dark) {
    final base = dark ? const Color(0xff152130) : const Color(0xfffbfdff);
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.lerp(base, Colors.white, dark ? .06 : .5)!.withValues(alpha: .89),
        base.withValues(alpha: dark ? .71 : .57),
      ],
    );
  }

  static Color edge(bool dark) =>
      Colors.white.withValues(alpha: dark ? .14 : .83);
  static const radius = 24.0;
  static const inset = 20.0;
  static const blur = 8.0;
  static const highlight = .48;
  static const motion = Duration(milliseconds: 260);
  static const button = 64.0;
  static const rim = 1.15;
}

class GlassScene extends InheritedWidget {
  const GlassScene({super.key, required this.mode, required super.child});
  final GlassMode mode;
  static GlassMode of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScene>()?.mode ??
      GlassMode.still;
  @override
  bool updateShouldNotify(GlassScene oldWidget) => mode != oldWidget.mode;
}

/// Paints a single shared backdrop. No per-row blur or perpetual frame ticker.
class Aurora extends CustomPainter {
  const Aurora(this.dark);
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = math.min(size.height, 820.0);
    final radius = math.min(w * .78, 500.0);
    for (final (x, y, c) in [
      (.04, .16, GlassTokens.blue),
      (.88, .24, GlassTokens.mint),
      (.62, .02, GlassTokens.mist),
      (.96, .97, GlassTokens.blue),
    ]) {
      final center = Offset(x * w, y * h);
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              c.withValues(alpha: dark ? .29 : .24),
              c.withValues(alpha: 0),
            ],
          ).createShader(rect),
      );
    }
    final path = Path()
      ..moveTo(-.1 * w, .30 * h)
      ..cubicTo(.25 * w, .03 * h, .55 * w, .45 * h, 1.1 * w, .035 * h)
      ..cubicTo(.62 * w, .58 * h, .28 * w, .14 * h, -.1 * w, .52 * h)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          colors: [
            GlassTokens.blue.withValues(alpha: .04),
            Colors.white.withValues(alpha: dark ? .07 : .34),
            GlassTokens.mint.withValues(alpha: .18),
          ],
        ).createShader(path.getBounds()),
    );
  }

  @override
  bool shouldRepaint(Aurora oldDelegate) => dark != oldDelegate.dark;
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final mode = GlassScene.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(GlassTokens.radius);
    final live = mode == GlassMode.ultra || mode == GlassMode.balanced;
    final tint = dark ? const Color(0xff101d36) : const Color(0xfff8fbff);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tint.withValues(alpha: live ? .16 : .74),
            tint.withValues(alpha: live ? .04 : .48),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? .21 : .73),
        ),
      ),
      child: child,
    );
    if (!live) return surface;
    final ultra = mode == GlassMode.ultra;
    return prism.LiquidGlass(
      borderRadius: radius,
      style: prism.LiquidGlassStyle.regular(prism.Theme.of(context).colorScheme)
          .copyWith(
            blur: ultra ? GlassTokens.blur : GlassTokens.blur * .5,
            refraction: ultra ? 48 : 28,
            rim: GlassTokens.highlight,
            rimWidth: GlassTokens.rim,
            dispersion: ultra ? .16 : 0,
          ),
      child: surface,
    );
  }
}
