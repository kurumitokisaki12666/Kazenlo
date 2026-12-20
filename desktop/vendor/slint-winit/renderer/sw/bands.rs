// Kazenlo Win32 large-window presentation for Slint 1.19.1.
// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Slint-Royalty-free-2.0 OR LicenseRef-Slint-Software-3.0
use super::{SoftBufferPixel, SoftwareRenderer};
use i_slint_renderer_software::LineBufferProvider;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use windows::Win32::{Foundation::HWND, Graphics::Gdi::*};

const ROWS: usize = 96;
struct Tile {
    hwnd: HWND,
    dc: HDC,
    pixels: Vec<SoftBufferPixel>,
    width: usize,
    height: usize,
    next: usize,
    ok: bool,
}

impl Drop for Tile {
    fn drop(&mut self) {
        // SAFETY: acquired for this window on this thread, never transferred.
        unsafe {
            let _ = ReleaseDC(Some(self.hwnd), self.dc);
        }
    }
}
impl LineBufferProvider for &mut Tile {
    type TargetPixel = SoftBufferPixel;
    fn process_line(
        &mut self,
        line: usize,
        range: std::ops::Range<usize>,
        draw: impl FnOnce(&mut [SoftBufferPixel]),
    ) {
        let y = line % ROWS;
        let offset = y * self.width;
        let full = range == (0..self.width);
        draw(&mut self.pixels[offset..offset + self.width][range]);
        // Never present incomplete tiles. Let the caller fall back to a full repaint.
        self.ok &= full && line == self.next;
        self.next += 1;
        if !self.ok || (y + 1 != ROWS && line + 1 != self.height) {
            return;
        }
        let w = self.width as i32;
        let h = (y + 1) as i32;
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: w,
                biHeight: -h,
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        // SAFETY: top-down 32-bit BGRX matches SoftBufferPixel. The tile owns
        // w * ROWS pixels and GDI consumes at most ROWS during this call.
        let rows = unsafe {
            StretchDIBits(
                self.dc,
                0,
                (line - y) as i32,
                w,
                h,
                0,
                0,
                w,
                h,
                Some(self.pixels.as_ptr().cast()),
                &info,
                DIB_RGB_COLORS,
                SRCCOPY,
            )
        };
        self.ok &= rows > 0;
    }
}

pub(super) fn present(
    renderer: &SoftwareRenderer,
    window: &winit::window::Window,
    width: u32,
    height: u32,
) -> bool {
    let Ok(handle) = window.window_handle() else {
        return false;
    };
    let RawWindowHandle::Win32(raw) = handle.as_raw() else {
        return false;
    };
    let hwnd = HWND(raw.hwnd.get() as _);
    let width = width as usize;
    let pixels = vec![SoftBufferPixel(0); width * ROWS];
    // SAFETY: the borrowed winit window outlives the DC and this synchronous draw.
    let dc = unsafe { GetDC(Some(hwnd)) };
    if dc.0.is_null() {
        return false;
    }
    let mut tile = Tile {
        hwnd,
        dc,
        pixels,
        width,
        height: height as usize,
        next: 0,
        ok: true,
    };
    renderer.render_by_line(&mut tile);
    tile.ok && tile.next == tile.height
}
