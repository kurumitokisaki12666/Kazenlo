import 'package:prism_ui/icons/glyph.dart';

/// Kazenlo's own signature 24x24 geometric Morphing Glyphs for `prism_ui`'s
/// Liquid Glass `NavigationDock` — sleek, aerodynamic, and unmistakably Kazenlo.
abstract final class KazenloGlyphs {
  /// 概览: Rounded speed-compass dial with aerodynamic needle cutout.
  static const overview = Glyph([
    GlyphCircle(12, 12, 8.6),
    GlyphPolyline([
      GlyphVertex(8.8, 15.2),
      GlyphVertex(11.1, 10.6),
      GlyphVertex(15.6, 8.4),
      GlyphVertex(13.4, 13.0),
    ], closed: true, role: GlyphRole.detail),
  ]);

  /// 代理: Kazenlo aerodynamic origami swift / paper-plane pointing NE.
  static const proxies = Glyph([
    GlyphPolyline([
      GlyphVertex(20.4, 3.8, 1.0),
      GlyphVertex(14.0, 20.4, 1.2),
      GlyphVertex(10.6, 13.4, 0.8),
      GlyphVertex(3.6, 10.0, 1.2),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(10.8, 13.2),
      GlyphVertex(15.6, 8.4),
    ], role: GlyphRole.detail),
  ]);

  /// 配置: Stacked isometric profile layers (3 crisp tiers).
  static const config = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 3.6, 1.0),
      GlyphVertex(20.4, 8.0, 1.0),
      GlyphVertex(12.0, 12.4, 1.0),
      GlyphVertex(3.6, 8.0, 1.0),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(4.2, 12.4),
      GlyphVertex(12.0, 16.4, 0.8),
      GlyphVertex(19.8, 12.4),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.2, 16.4),
      GlyphVertex(12.0, 20.4, 0.8),
      GlyphVertex(19.8, 16.4),
    ], role: GlyphRole.line),
  ]);

  /// 工具: Rounded diagnostic shield with lightning-bolt cutout inside.
  static const tools = Glyph([
    GlyphBox(3.8, 3.8, 20.2, 20.2, 5.2),
    GlyphPolyline([
      GlyphVertex(13.2, 6.8),
      GlyphVertex(8.4, 12.8),
      GlyphVertex(12.0, 12.8),
      GlyphVertex(10.8, 17.2),
      GlyphVertex(15.6, 11.2),
      GlyphVertex(12.0, 11.2),
    ], role: GlyphRole.detail),
  ]);

  /// 设置: Precision rounded hexagon nut with center ring cutout.
  static const settings = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 3.0, 2.0),
      GlyphVertex(19.8, 7.5, 2.0),
      GlyphVertex(19.8, 16.5, 2.0),
      GlyphVertex(12.0, 21.0, 2.0),
      GlyphVertex(4.2, 16.5, 2.0),
      GlyphVertex(4.2, 7.5, 2.0),
    ], closed: true),
    GlyphCircle(12, 12, 3.1, role: GlyphRole.detail),
  ]);

  /// 规则 (Desktop): Branching route nodes.
  static const rules = Glyph([
    GlyphCircle(6.5, 6.5, 2.4),
    GlyphCircle(17.5, 6.5, 2.4),
    GlyphCircle(12.0, 17.5, 2.4),
    GlyphPolyline([
      GlyphVertex(6.5, 9.2),
      GlyphVertex(6.5, 12.2, 1.8),
      GlyphVertex(12.0, 12.2),
      GlyphVertex(12.0, 14.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.5, 9.2),
      GlyphVertex(17.5, 12.2, 1.8),
      GlyphVertex(12.0, 12.2),
    ], role: GlyphRole.line),
  ]);

  /// 连接 (Desktop): Activity pulse.
  static const connections = Glyph([
    GlyphPolyline([
      GlyphVertex(3.2, 12.5),
      GlyphVertex(7.2, 12.5),
      GlyphVertex(9.8, 6.0, 0.8),
      GlyphVertex(14.2, 18.0, 0.8),
      GlyphVertex(16.8, 12.5),
      GlyphVertex(20.8, 12.5),
    ], role: GlyphRole.line),
  ]);

  /// 日志 (Desktop): Terminal console box with prompt chevron.
  static const logs = Glyph([
    GlyphBox(3.4, 4.4, 20.6, 19.6, 3.2),
    GlyphPolyline([
      GlyphVertex(7.5, 9.4),
      GlyphVertex(10.6, 12.0, 0.4),
      GlyphVertex(7.5, 14.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(12.4, 14.6),
      GlyphVertex(16.4, 14.6),
    ], role: GlyphRole.detail),
  ]);
}
