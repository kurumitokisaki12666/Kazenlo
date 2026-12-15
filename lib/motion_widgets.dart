import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Staggered spring-like fade + vertical slide entrance (inspired by Motion / Anime.js).
class MotionEntrance extends StatefulWidget {
  const MotionEntrance({
    required this.child,
    this.delay = Duration.zero,
    this.offsetY = 14,
    super.key,
  });

  final Widget child;
  final Duration delay;
  final double offsetY;

  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}

class _MotionEntranceState extends State<MotionEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.offsetY / 100),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack));
    if (widget.delay == Duration.zero) {
      _ctrl.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

/// Interactive spring-scale tactile button wrapper.
class SpringPress extends StatefulWidget {
  const SpringPress({
    required this.child,
    required this.onTap,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<SpringPress> createState() => _SpringPressState();
}

class _SpringPressState extends State<SpringPress> {
  var _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: widget.onTap == null ? null : (_) => setState(() => _pressed = true),
      onTapUp: widget.onTap == null ? null : (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// Animated Aurora Hero Card for Android VPN connect/disconnect with fluid
/// rotating gradient ring, breathing pulse, and tactile spring press.
class AuroraConnectHero extends StatefulWidget {
  const AuroraConnectHero({
    required this.connected,
    required this.busy,
    required this.nodeName,
    required this.statusText,
    required this.downRate,
    required this.upRate,
    required this.onToggle,
    super.key,
  });

  final bool connected;
  final bool busy;
  final String nodeName;
  final String statusText;
  final String downRate;
  final String upRate;
  final VoidCallback? onToggle;

  @override
  State<AuroraConnectHero> createState() => _AuroraConnectHeroState();
}

class _AuroraConnectHeroState extends State<AuroraConnectHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _orbit;

  @override
  void initState() {
    super.initState();
    _orbit = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
  }

  @override
  void dispose() {
    _orbit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Desk.of(context);
    final active = widget.connected;
    final primary = active ? colors.good : colors.accent;

    return AnimatedBuilder(
      animation: _orbit,
      builder: (context, _) {
        final t = _orbit.value;
        final pulse = 0.5 + 0.5 * math.sin(t * 2 * math.pi);
        final angle = t * 2 * math.pi;
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment(math.cos(angle) * 0.6, math.sin(angle) * 0.6),
              end: Alignment(-math.cos(angle) * 0.6, -math.sin(angle) * 0.6),
              colors: active
                  ? [
                      colors.good.withValues(alpha: colors.isDark ? 0.20 : 0.14),
                      colors.accent.withValues(alpha: colors.isDark ? 0.14 : 0.08),
                      colors.panelSolid,
                    ]
                  : [
                      colors.accent.withValues(alpha: colors.isDark ? 0.12 : 0.08),
                      colors.panelSolid,
                      colors.panelSolid,
                    ],
            ),
            border: Border.all(
              color: active
                  ? colors.good.withValues(alpha: 0.35 + 0.18 * pulse)
                  : colors.lineStrong,
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: primary.withValues(alpha: active ? 0.16 + 0.08 * pulse : 0.06),
                blurRadius: active ? 24 + 8 * pulse : 16,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: active ? colors.good : colors.subtle,
                              boxShadow: active
                                  ? [
                                      BoxShadow(
                                        color: colors.good.withValues(
                                          alpha: 0.55 + 0.3 * pulse,
                                        ),
                                        blurRadius: 8 + 4 * pulse,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              widget.statusText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: active ? colors.good : colors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.nodeName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: colors.ink,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '↓ ${widget.downRate}   ↑ ${widget.upRate}',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.inkSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                SpringPress(
                  onTap: widget.busy ? null : widget.onToggle,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: active
                            ? [colors.good, colors.accent]
                            : [colors.accent, colors.accent.withValues(alpha: 0.72)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: primary.withValues(alpha: 0.35 + 0.15 * pulse),
                          blurRadius: 16 + 6 * pulse,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Center(
                      child: widget.busy
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              active
                                  ? Icons.power_settings_new_rounded
                                  : Icons.bolt_rounded,
                              size: 28,
                              color: Colors.white,
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
