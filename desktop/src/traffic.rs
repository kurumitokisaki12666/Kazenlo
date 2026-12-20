use crate::ui::Desktop;
use slint::ComponentHandle;
use slint::{Image, Rgba8Pixel, SharedPixelBuffer};
use std::time::Instant;

pub fn human(n: u64) -> String {
    match n {
        0..1024 => format!("{n} B"),
        1024..1048576 => format!("{:.1} KB", n as f64 / 1024.),
        1048576..1073741824 => format!("{:.2} MB", n as f64 / 1048576.),
        _ => format!("{:.2} GB", n as f64 / 1073741824.),
    }
}
#[derive(Clone, Default)]
pub struct Traffic {
    last: Option<(Instant, u64, u64)>,
    samples: std::collections::VecDeque<(Instant, u64, u64)>,
}
impl Traffic {
    pub fn update(&mut self, now: Instant, down: u64, up: u64) {
        let (d, u) = match self.last.replace((now, down, up)) {
            Some((t, d, u))
                if now.duration_since(t).as_secs_f64() > 0.01
                    && now.duration_since(t).as_secs_f64() < 3. =>
            {
                let dt = now.duration_since(t).as_secs_f64();
                (
                    (down.saturating_sub(d) as f64 / dt) as u64,
                    (up.saturating_sub(u) as f64 / dt) as u64,
                )
            }
            _ => (0, 0),
        };
        self.samples
            .retain(|(t, _, _)| now.duration_since(*t).as_secs() < 60);
        self.samples.push_back((now, d, u));
        while self.samples.len() > 60 {
            self.samples.pop_front();
        }
    }
    pub fn totals(&self, b: &crate::history::Book) -> [u64; 2] {
        let (_, d, u) = self.last.unwrap_or((Instant::now(), 0, 0));
        b.totals(d, u)
    }
    pub fn present(&self, w: &Desktop, count: usize) {
        let (_, down, up) = self.last.unwrap_or((Instant::now(), 0, 0));
        let (d, u) = self.samples.back().map(|v| (v.1, v.2)).unwrap_or_default();
        w.set_download(format!("{}/s", human(d)).into());
        w.set_upload(format!("{}/s", human(u)).into());
        w.set_active_count(count.to_string().into());
        w.set_total_down(human(down).into());
        w.set_total_up(human(up).into());
        // Bound the two simultaneously live RGBA surfaces without stretching dots.
        let scale = w
            .window()
            .scale_factor()
            .min(680. / w.get_plot_w().max(1.))
            .min(360. / w.get_plot_h().max(1.));
        let width = (w.get_plot_w() * scale).round().clamp(120., 4096.) as i32;
        let height = (w.get_plot_h() * scale).round().clamp(24., 2160.) as i32;
        let spacing = (width as f32 / 60.).min(height as f32 / 20.);
        let size = (spacing * 0.30).clamp(1., 6.);
        let radius_limit = size.ceil() as i32;
        let mut buf = SharedPixelBuffer::<Rgba8Pixel>::new(width as u32, height as u32);
        let data = buf.make_mut_bytes();
        let peak = self
            .samples
            .iter()
            .map(|s| s.1.max(s.2))
            .max()
            .unwrap_or(0)
            .max(1024);
        for i in 0..60 {
            let (_, d, u) =
                self.samples
                    .iter()
                    .rev()
                    .nth(i)
                    .copied()
                    .unwrap_or((Instant::now(), 0, 0));
            for (dir, n, color) in [(1i32, d, [70, 165, 255]), (-1, u, [254, 163, 64])] {
                let levels = (9. * (n as f64 / peak as f64).sqrt()).ceil() as i32;
                for row in 0..levels.max(1) {
                    for dy in -radius_limit..=radius_limit {
                        for dx in -radius_limit..=radius_limit {
                            let radius = ((dx * dx + dy * dy) as f32).sqrt();
                            if radius > size {
                                continue;
                            }
                            let x = ((119 - i as i32 * 2) * width / 120) + dx;
                            let y = height / 2 - dir * ((row * 2 + 1) * height / 38) + dy;
                            if !(0..width).contains(&x) || !(0..height).contains(&y) {
                                continue;
                            }
                            let off = ((y * width + x) * 4) as usize;
                            data[off..off + 3].copy_from_slice(&color);
                            data[off + 3] =
                                ((size - radius).min(1.) * if n > 0 { 255. } else { 60. }) as u8;
                        }
                    }
                }
            }
        }
        w.set_chart(Image::from_rgba8(buf));
        // Renderer resize releases the old surfaces. Ask the process heap to
        // decommit unused pages once the new window size has settled.
        reclaim_after_resize(w);
    }
}

fn reclaim_after_resize(w: &Desktop) {
    use std::cell::Cell;
    thread_local! {static SIZE:Cell<(u32,u32)>=const {Cell::new((0,0))};}
    let size = w.window().size();
    let dimensions = (size.width, size.height);
    if SIZE.with(|last| last.replace(dimensions)) == dimensions {
        return;
    }
    let weak = w.as_weak();
    slint::Timer::single_shot(std::time::Duration::from_millis(300), move || {
        if let Some(w) = weak.upgrade()
            && w.window().size() == size
        {
            use windows_sys::Win32::System::Memory::*;
            let options = [1u32, 0u32]; // HEAP_OPTIMIZE_RESOURCES_INFORMATION, version 1
            unsafe {
                HeapSetInformation(
                    GetProcessHeap(),
                    HeapOptimizeResources,
                    options.as_ptr().cast(),
                    std::mem::size_of_val(&options),
                );
            }
        }
    });
}
#[test]
fn rates_reset_after_pause() {
    let t = Instant::now();
    let mut r = Traffic::default();
    for i in 0..80 {
        r.update(t + std::time::Duration::from_secs(i), i * 1024, 0);
    }
    assert_eq!(r.samples.len(), 60);
    assert_eq!(r.samples.back().unwrap().1, 1024);
    r.update(t + std::time::Duration::from_secs(150), 1, 2);
    assert_eq!(r.samples.len(), 1);
    assert_eq!(r.samples.back().unwrap().1, 0);
}
