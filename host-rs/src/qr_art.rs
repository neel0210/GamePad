use eframe::egui;
use qrcode::{Color, EcLevel, QrCode};

const DARK_OBSIDIAN: egui::Color32 = egui::Color32::from_rgb(20, 22, 29);
const ACCENT_RED_TOP: egui::Color32 = egui::Color32::from_rgb(183, 28, 28);
const ACCENT_RED_BRIGHT: egui::Color32 = egui::Color32::from_rgb(229, 57, 53);
const ACCENT_RED_EYE: egui::Color32 = egui::Color32::from_rgb(211, 47, 47);

/// Generates a high-contrast, EcLevel::H logo-styled QR image with a center logo emblem.
pub fn build_logo_qr_image(uri: &str) -> Option<egui::ColorImage> {
    let code = QrCode::with_error_correction_level(uri.as_bytes(), EcLevel::H).ok()?;
    let w = code.width();
    let quiet = 3usize;
    let total = w + quiet * 2;
    let scale = 10usize;
    let px_w = total * scale;

    let mut pixels = vec![egui::Color32::WHITE; px_w * px_w];
    let center = px_w as f32 * 0.5;
    let r_ball = (w as f32 * 0.115) * scale as f32;
    let r_halo = r_ball + scale as f32 * 0.55;

    // 1. Render QR modules (finder eyes + rounded logo-split data dots)
    for my in 0..w {
        for mx in 0..w {
            if code[(mx, my)] != Color::Dark {
                continue;
            }
            let cx = (mx + quiet) as f32 * scale as f32 + scale as f32 * 0.5;
            let cy = (my + quiet) as f32 * scale as f32 + scale as f32 * 0.5;
            if dist(cx, cy, center, center) < r_halo + scale as f32 * 0.45 {
                continue;
            }

            if is_finder_pattern(mx, my, w) {
                let col = if is_finder_core(mx, my, w) {
                    ACCENT_RED_EYE
                } else {
                    DARK_OBSIDIAN
                };
                draw_rounded_module(&mut pixels, px_w, mx + quiet, my + quiet, scale, col);
            } else {
                let col = if my < w / 2 {
                    ACCENT_RED_TOP
                } else {
                    DARK_OBSIDIAN
                };
                draw_circle_aa(&mut pixels, px_w, cx, cy, scale as f32 * 0.43, col);
            }
        }
    }

    // 2. Render center logo emblem (the inner logo)
    paint_center_logo(&mut pixels, px_w, center, r_halo, r_ball);

    Some(egui::ColorImage {
        size: [px_w, px_w],
        pixels,
    })
}

fn paint_center_logo(pixels: &mut [egui::Color32], px_w: usize, c: f32, r_halo: f32, r: f32) {
    let indigo = egui::Color32::from_rgb(61, 52, 139);
    let lo = (c - r_halo).max(0.0) as usize;
    let hi = (c + r_halo).min(px_w as f32 - 1.0) as usize;
    for py in lo..=hi {
        for px in lo..=hi {
            let (x, y) = (px as f32 + 0.5 - c, py as f32 + 0.5 - c);
            if x * x + y * y > r_halo * r_halo {
                continue;
            }
            let corner = r * 0.45;
            let qx = (x.abs() - (r - corner)).max(0.0);
            let qy = (y.abs() - (r - corner)).max(0.0);
            let in_tile = x.abs() <= r && y.abs() <= r && qx * qx + qy * qy <= corner * corner;
            let dpad = ((-0.62 * r..=0.22 * r).contains(&x) && y.abs() <= 0.14 * r)
                || ((-0.34 * r..=-0.06 * r).contains(&x) && y.abs() <= 0.42 * r);
            let button = dist(x, y, 0.52 * r, 0.0) <= 0.18 * r;
            pixels[py * px_w + px] = if !in_tile {
                egui::Color32::WHITE
            } else if dpad {
                egui::Color32::WHITE
            } else if button {
                ACCENT_RED_BRIGHT
            } else {
                indigo
            };
        }
    }
}

fn is_finder_pattern(x: usize, y: usize, w: usize) -> bool {
    (x < 7 && y < 7) || (x >= w - 7 && y < 7) || (x < 7 && y >= w - 7)
}

fn is_finder_core(x: usize, y: usize, w: usize) -> bool {
    ((2..=4).contains(&x) && (2..=4).contains(&y))
        || ((w - 5..=w - 3).contains(&x) && (2..=4).contains(&y))
        || ((2..=4).contains(&x) && (w - 5..=w - 3).contains(&y))
}

fn draw_rounded_module(
    pixels: &mut [egui::Color32],
    px_w: usize,
    mx: usize,
    my: usize,
    scale: usize,
    color: egui::Color32,
) {
    let x0 = mx * scale;
    let y0 = my * scale;
    for sy in 0..scale {
        for sx in 0..scale {
            pixels[(y0 + sy) * px_w + (x0 + sx)] = color;
        }
    }
}

fn draw_circle_aa(
    pixels: &mut [egui::Color32],
    px_w: usize,
    cx: f32,
    cy: f32,
    radius: f32,
    color: egui::Color32,
) {
    let min_x = (cx - radius - 1.0).max(0.0) as usize;
    let max_x = (cx + radius + 1.0).min(px_w as f32 - 1.0) as usize;
    let min_y = (cy - radius - 1.0).max(0.0) as usize;
    let max_y = (cy + radius + 1.0).min(px_w as f32 - 1.0) as usize;

    for py in min_y..=max_y {
        for px in min_x..=max_x {
            let d = dist(px as f32 + 0.5, py as f32 + 0.5, cx, cy);
            if d <= radius - 0.5 {
                pixels[py * px_w + px] = color;
            } else if d < radius + 0.5 {
                let cov = (radius + 0.5 - d).clamp(0.0, 1.0);
                let idx = py * px_w + px;
                pixels[idx] = lerp_color(pixels[idx], color, cov);
            }
        }
    }
}

fn dist(x1: f32, y1: f32, x2: f32, y2: f32) -> f32 {
    let dx = x1 - x2;
    let dy = y1 - y2;
    (dx * dx + dy * dy).sqrt()
}

fn lerp_color(a: egui::Color32, b: egui::Color32, t: f32) -> egui::Color32 {
    let inv = 1.0 - t;
    egui::Color32::from_rgb(
        (a.r() as f32 * inv + b.r() as f32 * t) as u8,
        (a.g() as f32 * inv + b.g() as f32 * t) as u8,
        (a.b() as f32 * inv + b.b() as f32 * t) as u8,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn logo_qr_builds_valid_square_image() {
        let img = build_logo_qr_image("gamepad://pair?v=2&name=TestPC&host=192.168.1.5&port=47890&secret=00112233445566778899aabbccddeeff") // gitleaks:allow
            .expect("QR image should build");
        assert_eq!(img.size[0], img.size[1]);
        assert!(img.size[0] >= 300);
    }
}
