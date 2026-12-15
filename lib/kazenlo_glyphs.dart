import 'package:prism_ui/icons/glyph.dart';

/// Crisp 24x24 vector glyphs designed for `prism_ui`'s `GlyphPainter` &
/// `NavigationDock`, smoothly morphing from outline to solid fill with
/// cutout details as the Liquid Glass lens glides over each tab.
abstract final class KazenloGlyphs {
  /// 概览 / 仪表盘: 2x2 rounded superellipse tiles (FlClash Dashboard style).
  static const overview = Glyph([
    GlyphBox(3.5, 3.5, 10.6, 10.6, 2.6),
    GlyphBox(13.4, 3.5, 20.5, 10.6, 2.6),
    GlyphBox(3.5, 13.4, 10.6, 20.5, 2.6),
    GlyphBox(13.4, 13.4, 20.5, 20.5, 2.6),
  ]);

  /// 代理: Globe body with meridian ellipse & equator cutout lines.
  static const proxies = Glyph([
    GlyphCircle(12, 12, 8.6),
    GlyphOval(8.4, 3.4, 15.6, 20.6, role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(3.4, 12),
      GlyphVertex(20.6, 12),
    ], role: GlyphRole.detail),
  ]);

  /// 配置: Folded document with top-right corner & cutout lines.
  static const config = Glyph([
    GlyphPolyline([
      GlyphVertex(5.2, 3.2, 2.2),
      GlyphVertex(14.0, 3.2),
      GlyphVertex(18.8, 8.0),
      GlyphVertex(18.8, 20.8, 2.2),
      GlyphVertex(5.2, 20.8, 2.2),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(13.8, 3.4),
      GlyphVertex(13.8, 8.2, 1.0),
      GlyphVertex(18.6, 8.2),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.2, 12.6),
      GlyphVertex(15.8, 12.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.2, 16.4),
      GlyphVertex(13.4, 16.4),
    ], role: GlyphRole.detail),
  ]);

  /// 工具: Toolbox briefcase with top handle & cutout clasp.
  static const tools = Glyph([
    GlyphBox(3.4, 7.6, 20.6, 19.6, 3.0),
    GlyphPolyline([
      GlyphVertex(8.6, 7.6),
      GlyphVertex(8.6, 4.4, 1.6),
      GlyphVertex(15.4, 4.4, 1.6),
      GlyphVertex(15.4, 7.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3.8, 12.6),
      GlyphVertex(20.2, 12.6),
    ], role: GlyphRole.detail),
    GlyphBox(10.4, 11.4, 13.6, 14.4, 1.0, role: GlyphRole.detail),
  ]);

  /// 设置: Precision dual sliders with morphing circle knobs.
  static const settings = Glyph([
    GlyphPolyline([
      GlyphVertex(3.8, 7.8),
      GlyphVertex(7.4, 7.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(13.4, 7.8),
      GlyphVertex(20.2, 7.8),
    ], role: GlyphRole.line),
    GlyphCircle(10.4, 7.8, 2.8),
    GlyphPolyline([
      GlyphVertex(3.8, 16.2),
      GlyphVertex(10.6, 16.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(16.6, 16.2),
      GlyphVertex(20.2, 16.2),
    ], role: GlyphRole.line),
    GlyphCircle(13.6, 16.2, 2.8),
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
