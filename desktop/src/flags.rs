//! Render the existing Kazenlo COLR v0 regional ligatures on demand. The Windows
//! system font would otherwise display two letters. Cache only used countries.
use slint::{Image, Rgba8Pixel, SharedPixelBuffer};
use std::{cell::RefCell, collections::HashMap};
use tiny_skia::{FillRule, Paint, PathBuilder, Pixmap, Transform};
use ttf_parser::{Face, GlyphId, OutlineBuilder, colr, gsub::SubstitutionSubtable};

const FONT: &[u8] = include_bytes!("../../assets/Flags.ttf");
thread_local! {static CACHE:RefCell<HashMap<(char,char),Image>>=RefCell::new(HashMap::new());}

struct Layers<'a> {
    font: Face<'a>,
    shape: PathBuilder,
    pixmap: Pixmap,
}
impl OutlineBuilder for Layers<'_> {
    fn move_to(&mut self, x: f32, y: f32) {
        self.shape.move_to(x, y);
    }
    fn line_to(&mut self, x: f32, y: f32) {
        self.shape.line_to(x, y);
    }
    fn quad_to(&mut self, x: f32, y: f32, a: f32, b: f32) {
        self.shape.quad_to(x, y, a, b);
    }
    fn curve_to(&mut self, x: f32, y: f32, a: f32, b: f32, c: f32, d: f32) {
        self.shape.cubic_to(x, y, a, b, c, d);
    }
    fn close(&mut self) {
        self.shape.close();
    }
}
// This embedded font has only solid v0 layers; there are no v1 clips or transforms.
impl<'a> colr::Painter<'a> for Layers<'a> {
    fn outline_glyph(&mut self, g: GlyphId) {
        let face = self.font.clone();
        face.outline_glyph(g, self);
    }
    fn paint(&mut self, p: colr::Paint<'a>) {
        if let Some(path) = std::mem::take(&mut self.shape).finish()
            && let colr::Paint::Solid(c) = p
        {
            let mut brush = Paint::default();
            brush.set_color_rgba8(c.red, c.green, c.blue, c.alpha);
            self.pixmap.fill_path(
                &path,
                &brush,
                FillRule::Winding,
                Transform::from_row(0.125, 0., 0., -0.125, 0., 47.),
                None,
            );
        }
    }
    fn push_clip(&mut self) {}
    fn push_clip_box(&mut self, _: colr::ClipBox) {}
    fn pop_clip(&mut self) {}
    fn push_layer(&mut self, _: colr::CompositeMode) {}
    fn pop_layer(&mut self) {}
    fn push_transform(&mut self, _: ttf_parser::Transform) {}
    fn pop_transform(&mut self) {}
}
fn render(a: char, b: char) -> Option<Pixmap> {
    let face = Face::parse(FONT, 0).ok()?;
    let (first, second) = (face.glyph_index(a)?, face.glyph_index(b)?);
    for lookup in face.tables().gsub?.lookups {
        for sub in lookup.subtables.into_iter::<SubstitutionSubtable>() {
            let SubstitutionSubtable::Ligature(sub) = sub else {
                continue;
            };
            let Some(idx) = sub.coverage.get(first) else {
                continue;
            };
            for pair in sub.ligature_sets.get(idx)? {
                if pair.components.len() != 1 || pair.components.get(0) != Some(second) {
                    continue;
                }
                let mut layers = Layers {
                    font: face.clone(),
                    shape: PathBuilder::new(),
                    pixmap: Pixmap::new(64, 46)?,
                };
                face.paint_color_glyph(
                    pair.glyph,
                    0,
                    ttf_parser::RgbaColor::new(255, 255, 255, 255),
                    &mut layers,
                )?;
                return Some(layers.pixmap);
            }
        }
    }
    None
}
pub fn clear() {
    CACHE.with_borrow_mut(|cache| cache.clear());
}
pub fn split(name: &str) -> (String, Image) {
    let ri = |c: char| ('\u{1f1e6}'..='\u{1f1ff}').contains(&c);
    for ((start, a), b) in name.char_indices().zip(name.chars().skip(1)) {
        if ri(a) && ri(b) {
            let image = CACHE.with_borrow_mut(|cache| {
                cache
                    .entry((a, b))
                    .or_insert_with(|| {
                        render(a, b)
                            .map(|p| {
                                Image::from_rgba8_premultiplied(
                                    SharedPixelBuffer::<Rgba8Pixel>::clone_from_slice(
                                        p.data(),
                                        64,
                                        46,
                                    ),
                                )
                            })
                            .unwrap_or_default()
                    })
                    .clone()
            });
            if image.size().width > 0 {
                return (
                    format!("{}{}", &name[..start], &name[start + 8..])
                        .trim()
                        .to_string(),
                    image,
                );
            }
        }
    }
    (name.into(), Image::default())
}
#[test]
fn embedded_flag_colors() {
    for (a, b) in [('🇯', '🇵'), ('🇭', '🇰'), ('🇸', '🇬'), ('🇺', '🇸')] {
        let p = render(a, b).unwrap();
        assert!(p.pixels().iter().any(|v| v.red() > 170 && v.green() < 110));
        assert!(
            p.pixels()
                .iter()
                .any(|v| v.red() > 225 && v.green() > 225 && v.blue() > 225)
        );
    }
}
