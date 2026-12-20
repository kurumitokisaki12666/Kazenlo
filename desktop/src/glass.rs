//! Analytic app backdrop, shared by bare canvas and refractive surfaces.
//! Sample in window coordinates. No desktop capture or animation timer.
use slint::{Image, Rgba8Pixel, SharedPixelBuffer};
fn scene(x: f32, y: f32, light: bool) -> [f32; 3] {
    let x = x / 1050.;
    let y = y / 780.;
    let halo = |cx: f32, cy: f32| {
        (1. - ((x - cx).powi(2) + (y - cy).powi(2)) * 2.3)
            .max(0.)
            .powi(2)
    };
    let blue = halo(0.08, 0.14);
    let mint = halo(1.08, 0.72);
    let lilac = halo(0.56, 1.06);
    let crest = (y - 0.54 + 0.19 * (x * 4.8 - 0.7).sin()).abs();
    let wave = (1. - crest * 4.5).max(0.).powi(3) + 0.6 * (1. - crest * 54.).max(0.).powi(2);
    if light {
        [
            234. - 29. * blue - 35. * mint + 6. * lilac,
            240. - 14. * blue - 18. * lilac + 9. * wave,
            248. + 6. * wave,
        ]
    } else {
        [
            12. + 14. * blue + 21. * lilac + 6. * wave,
            17. + 32. * blue + 38. * mint + 12. * wave,
            27. + 58. * blue + 31. * mint + 41. * lilac + 21. * wave,
        ]
    }
}
fn sample(x: f32, y: f32, rect: [f32; 4], light: bool, lens: f32) -> [u8; 4] {
    let [ox, oy, w, h] = rect;
    let (gx, gy) = (x + ox, y + oy);
    let mut rgb = scene(gx, gy, light);
    let mut alpha = 255;
    if lens > 0. {
        let r = 22f32.min(h * 0.5).min(w * 0.5);
        let u = x - w * 0.5;
        let v = y - h * 0.5;
        let a = u.abs() - w * 0.5 + r;
        let b = v.abs() - h * 0.5 + r;
        let z = (a.max(0.).powi(2) + b.max(0.).powi(2)).sqrt();
        let d = r - z - a.max(b).min(0.);
        if d < 0. {
            return [0; 4];
        }
        alpha = (d * 158.).min(255.) as u8;
        let (nx, ny) = if z > 0. {
            (a.max(0.) / z * u.signum(), b.max(0.) / z * v.signum())
        } else if a > b {
            (u.signum(), 0.)
        } else {
            (0., v.signum())
        };
        let t = (1. - d / r).clamp(0., 1.);
        // Refract through a convex rim with an air/glass index ratio of 1:1.48.
        let slope = t * ((1. - (t / 1.48).powi(2)).sqrt() - (1. - t * t).sqrt() / 1.48);
        let bend = 105. * slope;
        let highlight = (-nx * 0.54 - ny * 0.84).abs().powi(4) * t.powi(6);
        let mut blurred = [0.; 3];
        for (dx, dy) in [(-9., 0.), (9., 0.), (0., -9.), (0., 9.)] {
            let s = scene(gx + dx - nx * bend, gy + dy - ny * bend, light);
            for i in 0..3 {
                blurred[i] += s[i] * 0.25;
            }
        }
        for i in 0..3 {
            let tint = if light { 255. } else { [40., 52., 71.][i] };
            rgb[i] = blurred[i] * 0.56 + tint * 0.44 + highlight * 49. + t * t * 5.;
        }
    }
    [rgb[0] as u8, rgb[1] as u8, rgb[2] as u8, alpha]
}
pub fn render(x: f32, y: f32, w: f32, h: f32, light: bool, lens: f32) -> Image {
    if w <= 0. || h <= 0. {
        return Image::default();
    }
    let scale = if lens > 0. {
        0.76_f32.min(390. / w.max(1.)).min(320. / h.max(1.))
    } else {
        0.14
    };
    let cols = (w * scale).ceil().clamp(1., 1440.) as u32;
    let rows = (h * scale).ceil().clamp(1., 900.) as u32;
    let mut img = SharedPixelBuffer::<Rgba8Pixel>::new(cols, rows);
    for (i, pixel) in img
        .make_mut_bytes()
        .as_chunks_mut::<4>()
        .0
        .iter_mut()
        .enumerate()
    {
        let sx = ((i as u32 % cols) as f32 + 0.5) * w / cols as f32;
        let sy = ((i as u32 / cols) as f32 + 0.5) * h / rows as f32;
        pixel.copy_from_slice(&sample(sx, sy, [x, y, w, h], light, lens));
    }
    Image::from_rgba8(img)
}
// Refract the live chart through a cursor-sized lens. to_rgba8 shares the
// existing RGBA chart allocation; only the small result is rasterized.
pub fn inspect(chart: Image, x: f32, y: f32, w: f32, h: f32, light: bool) -> Image {
    let Some(src) = chart.to_rgba8() else {
        return Image::default();
    };
    if w < 1. || h < 1. || src.width() == 0 || src.height() == 0 {
        return Image::default();
    }
    let mut out = SharedPixelBuffer::<Rgba8Pixel>::new(132, 90);
    let pixels = src.as_bytes();
    for (i, p) in out
        .make_mut_bytes()
        .as_chunks_mut::<4>()
        .0
        .iter_mut()
        .enumerate()
    {
        let u = (i % 132) as f32 - 65.5;
        let v = (i / 132) as f32 - 44.5;
        let r = ((u.abs() - 21.).max(0.).powi(2) + v * v).sqrt() / 45.;
        if r >= 1. {
            continue;
        }
        let zoom = (0.60 + 0.35 * r.powi(6)) / 1.5;
        let ix =
            ((x + u * zoom) / w * src.width() as f32).clamp(0., (src.width() - 1) as f32) as usize;
        let iy = ((y + v * zoom) / h * src.height() as f32).clamp(0., (src.height() - 1) as f32)
            as usize;
        let k = (iy * src.width() as usize + ix) * 4;
        let a = pixels[k + 3] as f32 / 255.;
        let spec = r.powi(12) * (0.45 - v / 90.) * 116.;
        for j in 0..3 {
            let tint = if light {
                [231., 240., 252.][j]
            } else {
                [27., 44., 68.][j]
            };
            p[j] = (pixels[k + j] as f32 * a + tint * (1. - a) + spec) as u8;
        }
        p[3] = ((1. - r) * 7400.).min(249.) as u8;
    }
    Image::from_rgba8(out)
}
#[test]
fn lens_geometry_and_position() {
    let r = [40., 50., 300., 200.];
    assert_eq!(sample(1., 1., r, false, 1.)[3], 0);
    assert_ne!(
        sample(150., 3., r, false, 1.),
        sample(150., 3., r, false, 0.)
    );
    assert_ne!(
        sample(150., 3., r, false, 1.),
        sample(150., 3., [500., 500., 300., 200.], false, 1.)
    );
}
