use eframe::egui;
use qrcode::{Color, EcLevel, QrCode};

const DARK_OBSIDIAN: egui::Color32 = egui::Color32::from_rgb(20, 22, 29);
const POKE_RED_TOP: egui::Color32 = egui::Color32::from_rgb(183, 28, 28);
const POKE_RED_BRIGHT: egui::Color32 = egui::Color32::from_rgb(229, 57, 53);
const POKE_RED_EYE: egui::Color32 = egui::Color32::from_rgb(211, 47, 47);
const PEARL_WHITE: egui::Color32 = egui::Color32::from_rgb(248, 250, 252);
const PEARL_SHADOW: egui::Color32 = egui::Color32::from_rgb(220, 227, 236);
const POKE_GOLD: egui::Color32 = egui::Color32::from_rgb(255, 202, 40);
const CONNECTED_GREEN: egui::Color32 = egui::Color32::from_rgb(102, 187, 106);

/// Generates a high-contrast, EcLevel::H Pokéball-styled QR image with a center Pokéball emblem.
pub fn build_pokeball_qr_image(uri: &str) -> Option<egui::ColorImage> {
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

    // 1. Render QR modules (finder eyes + rounded Pokéball-split data dots)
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
                    POKE_RED_EYE
                } else {
                    DARK_OBSIDIAN
                };
                draw_rounded_module(&mut pixels, px_w, mx + quiet, my + quiet, scale, col);
            } else {
                let col = if my < w / 2 {
                    POKE_RED_TOP
                } else {
                    DARK_OBSIDIAN
                };
                draw_circle_aa(&mut pixels, px_w, cx, cy, scale as f32 * 0.43, col);
            }
        }
    }

    // 2. Render center Pokéball emblem (the inner Pokéball)
    paint_center_pokeball(&mut pixels, px_w, center, r_halo, r_ball);

    Some(egui::ColorImage {
        size: [px_w, px_w],
        pixels,
    })
}

/// Paints the outer Pokéball frame cradling the QR card on the egui canvas.
pub fn paint_outer_pokeball_frame(
    painter: &egui::Painter,
    qr_rect: egui::Rect,
    connected: bool,
) {
    let center = qr_rect.center();
    let outer_r = qr_rect.width() * 0.62;
    let half_w = outer_r;

    // Outer shadow / glow ring
    let glow_col = if connected {
        egui::Color32::from_rgba_unmultiplied(102, 187, 106, 36)
    } else {
        egui::Color32::from_rgba_unmultiplied(239, 83, 80, 32)
    };
    painter.circle_filled(center, outer_r + 6.0, glow_col);

    // Upper crimson hemisphere arc & lower pearl hemisphere arc
    paint_hemisphere(painter, center, outer_r, true, POKE_RED_BRIGHT);
    paint_hemisphere(painter, center, outer_r, false, egui::Color32::from_rgb(232, 236, 242));

    // Equator belt across the outer Pokéball
    let belt_half_h = 8.0;
    let belt_rect = egui::Rect::from_min_max(
        egui::pos2(center.x - half_w + 2.0, center.y - belt_half_h),
        egui::pos2(center.x + half_w - 2.0, center.y + belt_half_h),
    );
    painter.rect_filled(belt_rect, 2.0, DARK_OBSIDIAN);

    // Outer Pokéball rim stroke
    painter.circle_stroke(center, outer_r, egui::Stroke::new(4.5_f32, DARK_OBSIDIAN));

    // Side status nodes on the equator belt
    let node_col = if connected { CONNECTED_GREEN } else { POKE_GOLD };
    for dir in [-1.0_f32, 1.0_f32] {
        let nx = center.x + dir * (qr_rect.width() * 0.5 + (outer_r - qr_rect.width() * 0.5) * 0.5);
        let pos = egui::pos2(nx, center.y);
        painter.circle_filled(pos, 6.5, DARK_OBSIDIAN);
        painter.circle_filled(pos, 3.5, node_col);
    }

    // Crisp dark border around the white QR quiet-zone card
    painter.rect_filled(qr_rect.expand(4.0), 14.0, DARK_OBSIDIAN);
    painter.rect_filled(qr_rect.expand(1.0), 12.0, egui::Color32::WHITE);
}

fn paint_hemisphere(
    painter: &egui::Painter,
    center: egui::Pos2,
    radius: f32,
    top: bool,
    color: egui::Color32,
) {
    let steps = 48usize;
    let mut pts = Vec::with_capacity(steps + 1);
    for i in 0..=steps {
        let t = i as f32 / steps as f32;
        let angle = if top {
            std::f32::consts::PI + t * std::f32::consts::PI
        } else {
            t * std::f32::consts::PI
        };
        pts.push(egui::pos2(
            center.x + radius * angle.cos(),
            center.y + radius * angle.sin(),
        ));
    }
    painter.add(egui::Shape::convex_polygon(pts, color, egui::Stroke::NONE));
}

fn paint_center_pokeball(
    pixels: &mut [egui::Color32],
    px_w: usize,
    center: f32,
    r_halo: f32,
    r_ball: f32,
) {
    let r_border = r_ball;
    let r_inner = r_ball * 0.85;
    let belt_half = r_ball * 0.13;
    let btn_outer = r_ball * 0.34;
    let btn_mid = r_ball * 0.22;
    let btn_core = r_ball * 0.12;

    let min_i = ((center - r_halo - 2.0).max(0.0)) as usize;
    let max_i = ((center + r_halo + 2.0).min(px_w as f32 - 1.0)) as usize;

    for py in min_i..=max_i {
        for px in min_i..=max_i {
            let x = px as f32 + 0.5;
            let y = py as f32 + 0.5;
            let dx = x - center;
            let dy = y - center;
            let d = (dx * dx + dy * dy).sqrt();
            if d > r_halo {
                continue;
            }

            let target = if d > r_border {
                egui::Color32::WHITE
            } else if d <= btn_core {
                POKE_GOLD
            } else if d <= btn_mid {
                egui::Color32::WHITE
            } else if d <= btn_outer {
                DARK_OBSIDIAN
            } else if d > r_inner || dy.abs() <= belt_half {
                DARK_OBSIDIAN
            } else if dy < 0.0 {
                // Upper crimson half with subtle specular shine on top-left
                let shine_d = dist(dx, dy, -r_inner * 0.35, -r_inner * 0.38);
                if shine_d < r_inner * 0.22 {
                    egui::Color32::from_rgb(255, 138, 128)
                } else {
                    POKE_RED_BRIGHT
                }
            } else if dy > r_inner * 0.45 && dx > 0.0 {
                PEARL_SHADOW
            } else {
                PEARL_WHITE
            };

            // Anti-aliased edge blend at halo & outer ball rim
            let idx = py * px_w + px;
            if d > r_border && d <= r_border + 1.0 {
                let t = (d - r_border).clamp(0.0, 1.0);
                pixels[idx] = lerp_color(DARK_OBSIDIAN, egui::Color32::WHITE, t);
            } else {
                pixels[idx] = target;
            }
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
    fn pokeball_qr_builds_valid_square_image() {
        let img = build_pokeball_qr_image("pokepad://pair?name=TestPC&host=192.168.1.5&port=47890&pin=123456")
            .expect("QR image should build");
        assert_eq!(img.size[0], img.size[1]);
        assert!(img.size[0] >= 300);
    }
}
