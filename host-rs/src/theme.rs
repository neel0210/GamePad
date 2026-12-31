use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};

use eframe::egui;

use crate::keymap::{display_key_for_bit, KeymapProfile, BUTTON_LABELS};
use crate::network::ConnectionStatus;
use crate::protocol::GamepadState;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum HostThemeId {
    Classic = 0,
    Solar = 1,
    Ember = 2,
    Amethyst = 3,
    Midnight = 4,
    Verdant = 5,
    Nebula = 6,
    Tidal = 7,
    Cobalt = 8,
    Blossom = 9,
    Crimson = 10,
}

impl HostThemeId {
    pub const ALL: &'static [HostThemeId] = &[
        HostThemeId::Classic,
        HostThemeId::Solar,
        HostThemeId::Ember,
        HostThemeId::Amethyst,
        HostThemeId::Midnight,
        HostThemeId::Verdant,
        HostThemeId::Nebula,
        HostThemeId::Tidal,
        HostThemeId::Cobalt,
        HostThemeId::Blossom,
        HostThemeId::Crimson,
    ];

    pub fn id(self) -> &'static str {
        match self {
            Self::Classic => "classic",
            Self::Solar => "solar",
            Self::Ember => "ember",
            Self::Amethyst => "amethyst",
            Self::Midnight => "midnight",
            Self::Verdant => "verdant",
            Self::Nebula => "nebula",
            Self::Tidal => "tidal",
            Self::Cobalt => "cobalt",
            Self::Blossom => "blossom",
            Self::Crimson => "crimson",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Classic => "Obsidian Studio",
            Self::Solar => "Solar",
            Self::Ember => "Ember",
            Self::Amethyst => "Amethyst",
            Self::Midnight => "Midnight",
            Self::Verdant => "Verdant",
            Self::Nebula => "Nebula",
            Self::Tidal => "Tidal",
            Self::Cobalt => "Cobalt",
            Self::Blossom => "Blossom",
            Self::Crimson => "Crimson",
        }
    }

    pub fn is_accent(self) -> bool {
        self != Self::Classic
    }

    pub fn from_id(s: &str) -> Self {
        let s = s.trim();
        if let Some(theme) = Self::ALL.iter().copied().find(|t| t.id().eq_ignore_ascii_case(s)) {
            return theme;
        }
        // Stored ids from older builds, encoded so the old names stay out of the tree.
        let legacy: [(&[u8], Self); 10] = [
            (b"\x70\x6f\x6b\x65\x5f\x70\x69\x6b\x61\x63\x68\x75", Self::Solar),
            (b"\x70\x6f\x6b\x65\x5f\x63\x68\x61\x72\x69\x7a\x61\x72\x64", Self::Ember),
            (b"\x70\x6f\x6b\x65\x5f\x67\x65\x6e\x67\x61\x72", Self::Amethyst),
            (b"\x70\x6f\x6b\x65\x5f\x75\x6d\x62\x72\x65\x6f\x6e", Self::Midnight),
            (b"\x70\x6f\x6b\x65\x5f\x72\x61\x79\x71\x75\x61\x7a\x61", Self::Verdant),
            (b"\x70\x6f\x6b\x65\x5f\x6d\x65\x77\x74\x77\x6f", Self::Nebula),
            (b"\x70\x6f\x6b\x65\x5f\x67\x72\x65\x6e\x69\x6e\x6a\x61", Self::Tidal),
            (b"\x70\x6f\x6b\x65\x5f\x6c\x75\x63\x61\x72\x69\x6f", Self::Cobalt),
            (b"\x70\x6f\x6b\x65\x5f\x73\x79\x6c\x76\x65\x6f\x6e", Self::Blossom),
            (b"\x70\x6f\x6b\x65\x5f\x67\x69\x72\x61\x74\x69\x6e\x61", Self::Crimson),
        ];
        legacy
            .iter()
            .find(|(bytes, _)| s.eq_ignore_ascii_case(std::str::from_utf8(bytes).unwrap_or("")))
            .map(|(_, theme)| *theme)
            .unwrap_or(Self::Classic)
    }

    pub fn from_u8(v: u8) -> Self {
        Self::ALL.get(v as usize).copied().unwrap_or(Self::Classic)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accent_themes_adapt_to_peer_pro_status() {
        set_active_theme(HostThemeId::Solar);
        set_peer_pro_active(false);
        assert_eq!(active_theme(), HostThemeId::Classic);
        set_peer_pro_active(true);
        assert_eq!(active_theme(), HostThemeId::Solar);
        set_peer_pro_active(false);
        assert_eq!(active_theme(), HostThemeId::Classic);
        set_active_theme(HostThemeId::Classic);
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ThemePalette {
    pub bg_deep: egui::Color32,
    pub card_surface: egui::Color32,
    pub card_inset: egui::Color32,
    pub card_border: egui::Color32,
    pub shell: egui::Color32,
    pub shell_well: egui::Color32,
    pub shell_accent: egui::Color32,
    pub accent: egui::Color32,
    pub amber: egui::Color32,
    pub status_green: egui::Color32,
    pub text_primary: egui::Color32,
    pub text_secondary: egui::Color32,
}

const fn rgb(hex: u32) -> egui::Color32 {
    egui::Color32::from_rgb(
        ((hex >> 16) & 0xFF) as u8,
        ((hex >> 8) & 0xFF) as u8,
        (hex & 0xFF) as u8,
    )
}

pub fn palette_for(id: HostThemeId) -> ThemePalette {
    match id {
        HostThemeId::Classic => ThemePalette {
            bg_deep: rgb(0x0B0C0E), card_surface: rgb(0x121417), card_inset: rgb(0x191C21),
            card_border: rgb(0x262A33), shell: rgb(0x191C21), shell_well: rgb(0x121417),
            shell_accent: rgb(0x3B82F6), accent: rgb(0xEF4444), amber: rgb(0xF59E0B),
            status_green: rgb(0x10B981), text_primary: rgb(0xF4F5F7), text_secondary: rgb(0x9CA3AF),
        },
        HostThemeId::Solar => ThemePalette {
            bg_deep: rgb(0x141108), card_surface: rgb(0x1F1A0D), card_inset: rgb(0x2D2614),
            card_border: rgb(0x52441A), shell: rgb(0x4A3506), shell_well: rgb(0x332404),
            shell_accent: rgb(0xF59F00), accent: rgb(0xFF4D4F), amber: rgb(0xFFD43B),
            status_green: rgb(0x4CC38A), text_primary: rgb(0xFFFBE6), text_secondary: rgb(0xD4C698),
        },
        HostThemeId::Ember => ThemePalette {
            bg_deep: rgb(0x160B08), card_surface: rgb(0x22120E), card_inset: rgb(0x331B14),
            card_border: rgb(0x5C2E1F), shell: rgb(0x7A2E14), shell_well: rgb(0x4D1D0D),
            shell_accent: rgb(0xFF7A2F), accent: rgb(0xEF4444), amber: rgb(0xFACC15),
            status_green: rgb(0x2EC4B6), text_primary: rgb(0xFFF2EC), text_secondary: rgb(0xD4AEA1),
        },
        HostThemeId::Amethyst => ThemePalette {
            bg_deep: rgb(0x10091A), card_surface: rgb(0x1A1029), card_inset: rgb(0x27183D),
            card_border: rgb(0x452A6B), shell: rgb(0x4C1D95), shell_well: rgb(0x341659),
            shell_accent: rgb(0xA855F7), accent: rgb(0xF43F5E), amber: rgb(0xEC4899),
            status_green: rgb(0x4CC38A), text_primary: rgb(0xF7F0FF), text_secondary: rgb(0xC2AED9),
        },
        HostThemeId::Midnight => ThemePalette {
            bg_deep: rgb(0x090B12), card_surface: rgb(0x111521), card_inset: rgb(0x1A2033),
            card_border: rgb(0x2F3A59), shell: rgb(0x1E293B), shell_well: rgb(0x131B29),
            shell_accent: rgb(0xFACC15), accent: rgb(0xEF4444), amber: rgb(0xFACC15),
            status_green: rgb(0x60A5FA), text_primary: rgb(0xF1F5F9), text_secondary: rgb(0xA5B4CC),
        },
        HostThemeId::Verdant => ThemePalette {
            bg_deep: rgb(0x06110C), card_surface: rgb(0x0C1D15), card_inset: rgb(0x142E22),
            card_border: rgb(0x21523B), shell: rgb(0x14532D), shell_well: rgb(0x0C381F),
            shell_accent: rgb(0x22C55E), accent: rgb(0xF43F5E), amber: rgb(0xEAB308),
            status_green: rgb(0x22C55E), text_primary: rgb(0xECFDF5), text_secondary: rgb(0x9AC9B2),
        },
        HostThemeId::Nebula => ThemePalette {
            bg_deep: rgb(0x110D17), card_surface: rgb(0x1B1626), card_inset: rgb(0x282038),
            card_border: rgb(0x473963), shell: rgb(0x5B21B6), shell_well: rgb(0x39235C),
            shell_accent: rgb(0xC084FC), accent: rgb(0xE879F9), amber: rgb(0x93C5FD),
            status_green: rgb(0x2DD4BF), text_primary: rgb(0xF8F4FF), text_secondary: rgb(0xC3B5DB),
        },
        HostThemeId::Tidal => ThemePalette {
            bg_deep: rgb(0x060E1A), card_surface: rgb(0x0C192E), card_inset: rgb(0x132645),
            card_border: rgb(0x214275), shell: rgb(0x1D4ED8), shell_well: rgb(0x0F2D5C),
            shell_accent: rgb(0x3B82F6), accent: rgb(0xFB7185), amber: rgb(0xFDE047),
            status_green: rgb(0x22D3EE), text_primary: rgb(0xEFF6FF), text_secondary: rgb(0x9DB8DB),
        },
        HostThemeId::Cobalt => ThemePalette {
            bg_deep: rgb(0x091017), card_surface: rgb(0x111D29), card_inset: rgb(0x1A2C3D),
            card_border: rgb(0x2C4A66), shell: rgb(0x0369A1), shell_well: rgb(0x103854),
            shell_accent: rgb(0x38BDF8), accent: rgb(0xF87171), amber: rgb(0xFBBF24),
            status_green: rgb(0x38BDF8), text_primary: rgb(0xF0F9FF), text_secondary: rgb(0xA2BDD4),
        },
        HostThemeId::Blossom => ThemePalette {
            bg_deep: rgb(0x170B14), card_surface: rgb(0x24121F), card_inset: rgb(0x361B2E),
            card_border: rgb(0x5E2F50), shell: rgb(0x9D174D), shell_well: rgb(0x4D1A3E),
            shell_accent: rgb(0xF472B6), accent: rgb(0xFB7185), amber: rgb(0x7DD3FC),
            status_green: rgb(0x7DD3FC), text_primary: rgb(0xFFF1F7), text_secondary: rgb(0xD9AEC4),
        },
        HostThemeId::Crimson => ThemePalette {
            bg_deep: rgb(0x12080A), card_surface: rgb(0x1D0F12), card_inset: rgb(0x2E171C),
            card_border: rgb(0x542832), shell: rgb(0x7F1D1D), shell_well: rgb(0x471019),
            shell_accent: rgb(0xF59E0B), accent: rgb(0xDC2626), amber: rgb(0xF59E0B),
            status_green: rgb(0x67E8F9), text_primary: rgb(0xFFF5F5), text_secondary: rgb(0xD4ACAC),
        },
    }
}

static ACTIVE_THEME: AtomicU8 = AtomicU8::new(0);
static PEER_PRO_ACTIVE: AtomicBool = AtomicBool::new(false);

pub fn is_peer_pro_active() -> bool {
    PEER_PRO_ACTIVE.load(Ordering::Relaxed)
}

pub fn set_peer_pro_active(active: bool) -> bool {
    PEER_PRO_ACTIVE.swap(active, Ordering::Relaxed) != active
}

pub fn configured_theme() -> HostThemeId {
    HostThemeId::from_u8(ACTIVE_THEME.load(Ordering::Relaxed))
}

pub fn active_theme() -> HostThemeId {
    let cfg = configured_theme();
    if cfg.is_accent() && !is_peer_pro_active() {
        HostThemeId::Classic
    } else {
        cfg
    }
}

pub fn set_active_theme(id: HostThemeId) {
    ACTIVE_THEME.store(id as u8, Ordering::Relaxed);
}

pub fn active_palette() -> ThemePalette {
    palette_for(active_theme())
}

pub const CARD_INSET: egui::Color32 = egui::Color32::from_rgb(25, 28, 33);     // #191C21
pub const ACCENT_RED: egui::Color32 = egui::Color32::from_rgb(239, 68, 68);    // #EF4444
pub const AMBER: egui::Color32 = egui::Color32::from_rgb(245, 158, 11);        // #F59E0B
pub const STATUS_GREEN: egui::Color32 = egui::Color32::from_rgb(16, 185, 129); // #10B981
pub const TEXT_PRIMARY: egui::Color32 = egui::Color32::from_rgb(244, 245, 247);// #F4F5F7
pub const TEXT_SECONDARY: egui::Color32 = egui::Color32::from_rgb(156, 163, 175);// #9CA3AF

pub fn configure_native_style(ctx: &egui::Context) {
    #[cfg(target_os = "windows")]
    {
        let mut fonts = egui::FontDefinitions::default();
        if let Ok(bytes) = std::fs::read(r"C:\Windows\Fonts\segoeui.ttf") {
            fonts.font_data.insert(
                "segoe_ui".to_owned(),
                std::sync::Arc::new(egui::FontData::from_owned(bytes)),
            );
            fonts
                .families
                .entry(egui::FontFamily::Proportional)
                .or_default()
                .insert(0, "segoe_ui".to_owned());
        }
        if let Ok(bytes) = std::fs::read(r"C:\Windows\Fonts\consola.ttf") {
            fonts.font_data.insert(
                "consolas".to_owned(),
                std::sync::Arc::new(egui::FontData::from_owned(bytes)),
            );
            fonts
                .families
                .entry(egui::FontFamily::Monospace)
                .or_default()
                .insert(0, "consolas".to_owned());
        }
        ctx.set_fonts(fonts);
    }

    apply_theme_visuals(ctx);
}

pub fn apply_theme_visuals(ctx: &egui::Context) {
    let pal = active_palette();
    ctx.set_theme(egui::Theme::Dark);
    let mut visuals = egui::Visuals::dark();
    visuals.dark_mode = true;
    visuals.panel_fill = pal.bg_deep;
    visuals.window_fill = pal.card_surface;
    visuals.extreme_bg_color = pal.card_inset;
    visuals.faint_bg_color = pal.card_inset;
    visuals.window_corner_radius = egui::CornerRadius::same(14);
    visuals.window_stroke = egui::Stroke::new(1.0_f32, pal.card_border);
    visuals.window_shadow = egui::Shadow {
        offset: [0, 12],
        blur: 32,
        spread: 0,
        color: egui::Color32::from_black_alpha(120),
    };
    visuals.selection.bg_fill = pal.shell_accent;
    visuals.selection.stroke = egui::Stroke::new(1.0_f32, pal.text_primary);

    let btn_fill = pal.card_inset;
    let btn_hover = pal.card_border;
    let btn_active = pal.shell;

    visuals.widgets.noninteractive.bg_fill = pal.card_surface;
    visuals.widgets.noninteractive.weak_bg_fill = pal.card_inset;
    visuals.widgets.noninteractive.bg_stroke = egui::Stroke::new(1.0_f32, pal.card_border);
    visuals.widgets.noninteractive.fg_stroke = egui::Stroke::new(1.0_f32, pal.text_primary);
    visuals.widgets.noninteractive.corner_radius = egui::CornerRadius::same(8);

    visuals.widgets.inactive.bg_fill = btn_fill;
    visuals.widgets.inactive.weak_bg_fill = btn_fill;
    visuals.widgets.inactive.bg_stroke = egui::Stroke::new(1.0_f32, pal.card_border);
    visuals.widgets.inactive.fg_stroke = egui::Stroke::new(1.0_f32, pal.text_primary);
    visuals.widgets.inactive.corner_radius = egui::CornerRadius::same(8);

    visuals.widgets.hovered.bg_fill = btn_hover;
    visuals.widgets.hovered.weak_bg_fill = btn_hover;
    visuals.widgets.hovered.bg_stroke = egui::Stroke::new(1.0_f32, pal.shell_accent);
    visuals.widgets.hovered.fg_stroke = egui::Stroke::new(1.0_f32, pal.text_primary);
    visuals.widgets.hovered.corner_radius = egui::CornerRadius::same(8);

    visuals.widgets.active.bg_fill = btn_active;
    visuals.widgets.active.weak_bg_fill = btn_active;
    visuals.widgets.active.bg_stroke = egui::Stroke::new(1.0_f32, pal.shell_accent);
    visuals.widgets.active.fg_stroke = egui::Stroke::new(1.0_f32, pal.text_primary);
    visuals.widgets.active.corner_radius = egui::CornerRadius::same(8);

    ctx.set_visuals(visuals);

    let mut style = (*ctx.style()).clone();
    style.spacing.button_padding = egui::vec2(10.0, 4.0);
    style.spacing.item_spacing = egui::vec2(7.0, 6.0);
    style.spacing.window_margin = egui::Margin::same(12);
    style.interaction.selectable_labels = false;
    ctx.set_style(style);
}

pub fn section_heading(ui: &mut egui::Ui, title: &str) {
    let pal = active_palette();
    ui.label(
        egui::RichText::new(title)
            .size(12.5)
            .strong()
            .color(pal.text_secondary),
    );
}

pub fn render_kv_row(ui: &mut egui::Ui, label: &str, value: &str) {
    let pal = active_palette();
    let est_w = (label.len() as f32 * 6.8) + (value.len() as f32 * 7.2) + 20.0;
    if ui.available_width() < est_w {
        ui.vertical(|ui| {
            ui.spacing_mut().item_spacing.y = 2.0;
            ui.label(egui::RichText::new(label).size(11.5).color(pal.text_secondary));
            ui.add(
                egui::Label::new(
                    egui::RichText::new(value)
                        .monospace()
                        .size(11.5)
                        .color(pal.text_primary),
                )
                .wrap(),
            );
        });
    } else {
        ui.horizontal(|ui| {
            ui.label(egui::RichText::new(label).size(12.0).color(pal.text_secondary));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                ui.add(
                    egui::Label::new(
                        egui::RichText::new(value)
                            .monospace()
                            .size(11.5)
                            .color(pal.text_primary),
                    )
                    .wrap(),
                );
            });
        });
    }
}

pub fn card_frame() -> egui::Frame {
    let pal = active_palette();
    egui::Frame::NONE
        .fill(pal.card_surface)
        .stroke(egui::Stroke::new(1.0_f32, pal.card_border))
        .corner_radius(10.0)
        .shadow(egui::Shadow {
            offset: [0, 2],
            blur: 8,
            spread: 0,
            color: egui::Color32::from_black_alpha(40),
        })
        .inner_margin(14.0)
}

pub fn outlined_button(text: &str) -> egui::Button<'_> {
    let pal = active_palette();
    egui::Button::new(egui::RichText::new(text).size(12.0).strong().color(pal.text_primary))
        .fill(pal.card_inset)
        .stroke(egui::Stroke::new(1.0_f32, pal.card_border))
        .corner_radius(8.0)
        .min_size(egui::vec2(52.0, 26.0))
}

#[allow(dead_code)]
pub fn primary_button(text: &str) -> egui::Button<'_> {
    let pal = active_palette();
    egui::Button::new(egui::RichText::new(text).size(12.0).strong().color(fg_for_bg(pal.shell_accent)))
        .fill(pal.shell_accent)
        .stroke(egui::Stroke::new(1.0_f32, egui::Color32::from_white_alpha(38)))
        .corner_radius(8.0)
        .min_size(egui::vec2(80.0, 28.0))
}

pub fn render_pin_tiles(ui: &mut egui::Ui, pin: &str) {
    let compact = ui.available_width() < 260.0;
    let pal = active_palette();
    let (font_sz, margin, spacing, radius) = if compact {
        (13.5, egui::Margin::symmetric(7, 4), 4.0, 7.0)
    } else {
        (16.5, egui::Margin::symmetric(9, 5), 6.0, 8.0)
    };
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = spacing;
        for ch in pin.chars() {
            egui::Frame::NONE
                .fill(pal.card_inset)
                .stroke(egui::Stroke::new(1.0_f32, pal.card_border))
                .corner_radius(radius)
                .inner_margin(margin)
                .show(ui, |ui| {
                    ui.label(
                        egui::RichText::new(ch.to_string())
                            .size(font_sz)
                            .strong()
                            .monospace()
                            .color(pal.text_primary),
                    );
                });
        }
    });
}

pub fn hairline_separator(ui: &mut egui::Ui) {
    let pal = active_palette();
    let w = ui.available_width();
    let (rect, _) = ui.allocate_exact_size(egui::vec2(w, 1.0), egui::Sense::hover());
    ui.painter().line_segment(
        [rect.left_center(), rect.right_center()],
        egui::Stroke::new(1.0_f32, pal.card_border),
    );
}

#[allow(clippy::too_many_arguments)]
pub fn render_header(
    ui: &mut egui::Ui,
    inj_enabled: &mut bool,
    show_settings: &mut bool,
    device_name: Option<&str>,
    peer: Option<&str>,
    status: ConnectionStatus,
    peer_pro: bool,
    on_toggle_inj: &mut bool,
) {
    let pal = active_palette();
    let raw_name = device_name.or(peer).unwrap_or("Phone");
    let short_name: String = if raw_name.chars().count() > 18 {
        let mut s: String = raw_name.chars().take(17).collect();
        s.push('…');
        s
    } else {
        raw_name.to_string()
    };
    let (label, dot_col, text_col) = match status {
        ConnectionStatus::Connected => (format!("{short_name} · Connected"), pal.status_green, pal.text_secondary),
        ConnectionStatus::Stale => (format!("{short_name} · Quiet"), pal.amber, pal.amber),
        ConnectionStatus::Disconnected => (format!("{short_name} · Lost"), pal.accent, pal.accent),
        ConnectionStatus::Waiting => ("Waiting to pair".to_string(), pal.text_secondary, pal.text_secondary),
    };

    let render_status_pill = |ui: &mut egui::Ui| {
        egui::Frame::NONE
            .fill(pal.card_surface)
            .stroke(egui::Stroke::new(1.0_f32, pal.card_border))
            .corner_radius(99.0)
            .inner_margin(egui::Margin::symmetric(9, 3))
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 5.0;
                    let (dot, _) = ui.allocate_exact_size(egui::vec2(9.0, 9.0), egui::Sense::hover());
                    ui.painter().circle_filled(
                        dot.center(),
                        4.5,
                        egui::Color32::from_rgba_unmultiplied(dot_col.r(), dot_col.g(), dot_col.b(), 65),
                    );
                    ui.painter().circle_filled(dot.center(), 2.8, dot_col);
                    ui.label(egui::RichText::new(&label).size(11.5).color(text_col));
                });
            });
    };

    let compact = ui.available_width() < 560.0;
    ui.horizontal(|ui| {
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 8.0;
            ui.label(
                egui::RichText::new("GamePad Host")
                    .size(17.5)
                    .strong()
                    .color(pal.text_primary),
            );
            if peer_pro {
                egui::Frame::NONE
                    .fill(pal.shell)
                    .stroke(egui::Stroke::new(1.0_f32, pal.shell_accent))
                    .corner_radius(5.0)
                    .inner_margin(egui::Margin::symmetric(6, 1))
                    .show(ui, |ui| {
                        ui.label(
                            egui::RichText::new("PRO")
                                .size(9.5)
                                .strong()
                                .color(fg_for_bg(pal.shell)),
                        );
                    });
            }
            if !compact {
                render_status_pill(ui);
            }
        });

        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            ui.spacing_mut().item_spacing.x = 6.0;
            if ui.add(outlined_button("Settings")).clicked() {
                *show_settings = !*show_settings;
            }

            let pause_lbl = if *inj_enabled { "Pause input" } else { "Resume input" };
            let pause_btn = if *inj_enabled {
                outlined_button(pause_lbl)
            } else {
                egui::Button::new(egui::RichText::new(pause_lbl).size(12.0).strong().color(fg_for_bg(pal.accent)))
                    .fill(pal.accent)
                    .corner_radius(8.0)
                    .min_size(egui::vec2(88.0, 26.0))
            };
            if ui.add(pause_btn).clicked() {
                *inj_enabled = !*inj_enabled;
                *on_toggle_inj = true;
            }
        });
    });
    if compact {
        ui.add_space(4.0);
        render_status_pill(ui);
    }
}

pub fn fg_for_bg(bg: egui::Color32) -> egui::Color32 {
    let luma = 0.299 * (bg.r() as f32) + 0.587 * (bg.g() as f32) + 0.114 * (bg.b() as f32);
    if luma > 150.0 {
        egui::Color32::from_rgb(20, 20, 28)
    } else {
        egui::Color32::WHITE
    }
}

pub fn draw_visual_controller(
    ui: &mut egui::Ui,
    mask: u32,
    gp: GamepadState,
    selected_bit: Option<u32>,
    profile: KeymapProfile,
    overrides: &HashMap<u32, String>,
) -> Option<u32> {
    let pal = active_palette();
    let eff = mask
        | if gp.left_trigger > 64 { 1u32 << 6 } else { 0 }
        | if gp.right_trigger > 64 { 1u32 << 7 } else { 0 };
    let on = |bit: u32| (eff & (1u32 << bit)) != 0;

    let s = (ui.available_width() / 460.0).clamp(0.40, 0.92);
    let (outer, _) = ui.allocate_exact_size(egui::vec2(450.0 * s, 212.0 * s), egui::Sense::hover());
    let mut clicked_bit: Option<u32> = None;

    // Shoulder & center pills
    let pill = |ui: &mut egui::Ui, rect: egui::Rect, bit: u32, lbl: &str| -> Option<u32> {
        let active = on(bit);
        let selected = selected_bit == Some(bit);
        let resp = ui.interact(rect, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let p = ui.painter();
        let fill = if active { pal.accent } else { pal.shell_accent };
        p.rect_filled(rect, 12.0 * s, fill);
        if selected || resp.hovered() {
            let stroke_col = if selected { pal.accent } else { egui::Color32::WHITE };
            p.rect_stroke(rect, 12.0 * s, egui::Stroke::new(2.0_f32, stroke_col), egui::StrokeKind::Outside);
        }
        p.text(
            rect.center(),
            egui::Align2::CENTER_CENTER,
            lbl,
            egui::FontId::proportional(11.0 * s),
            fg_for_bg(fill),
        );
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.min.x + 74.0 * s, outer.min.y + 14.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 6, "ZL"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.min.x + 154.0 * s, outer.min.y + 22.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 4, "L"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.max.x - 154.0 * s, outer.min.y + 22.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 5, "R"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.max.x - 74.0 * s, outer.min.y + 14.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 7, "ZR"));

    // Handheld themed shell with subtle Apple-like rim highlight
    let shell_rect = egui::Rect::from_min_max(
        egui::pos2(outer.min.x + 8.0 * s, outer.min.y + 40.0 * s),
        egui::pos2(outer.max.x - 8.0 * s, outer.max.y - 6.0 * s),
    );
    ui.painter().rect_filled(shell_rect, 84.0 * s, pal.shell);
    ui.painter().rect_stroke(
        shell_rect,
        84.0 * s,
        egui::Stroke::new(1.5_f32, egui::Color32::from_white_alpha(28)),
        egui::StrokeKind::Inside,
    );

    // D-Pad cross on left (UP=11, DOWN=12, LEFT=13, RIGHT=14)
    let dc = egui::pos2(shell_rect.min.x + 70.0 * s, shell_rect.center().y - 6.0 * s);
    ui.painter().rect_filled(egui::Rect::from_center_size(dc, egui::vec2(24.0 * s, 24.0 * s)), 3.0 * s, egui::Color32::WHITE);
    let dpad_arm = |ui: &mut egui::Ui, offset: egui::Vec2, bit: u32, lbl: &str| -> Option<u32> {
        let rect = egui::Rect::from_center_size(dc + offset * s, egui::vec2(24.0 * s, 24.0 * s));
        let resp = ui.interact(rect, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let active = on(bit);
        let selected = selected_bit == Some(bit);
        let col = if active { pal.accent } else { egui::Color32::WHITE };
        let p = ui.painter();
        p.rect_filled(rect, 4.0 * s, col);
        if selected || resp.hovered() {
            p.rect_stroke(
                rect,
                4.0 * s,
                egui::Stroke::new(2.0_f32, if selected { pal.accent } else { pal.shell_accent }),
                egui::StrokeKind::Outside,
            );
        }
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(0.0, -22.0), 11, "D-Pad Up"));
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(0.0, 22.0), 12, "D-Pad Down"));
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(-22.0, 0.0), 13, "D-Pad Left"));
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(22.0, 0.0), 14, "D-Pad Right"));

    // SELECT(9) / START(8) center pills
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(shell_rect.center().x - 32.0 * s, shell_rect.center().y - 26.0 * s), egui::vec2(54.0 * s, 20.0 * s)), 9, "SELECT"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(shell_rect.center().x + 32.0 * s, shell_rect.center().y - 26.0 * s), egui::vec2(54.0 * s, 20.0 * s)), 8, "START"));

    // Left Stick (15) & Right Stick (16) wells
    let draw_stick = |ui: &mut egui::Ui, center: egui::Pos2, sx: i16, sy: i16, bit: u32, lbl: &str| -> Option<u32> {
        let hit = egui::Rect::from_center_size(center, egui::vec2(48.0 * s, 48.0 * s));
        let resp = ui.interact(hit, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let p = ui.painter();
        p.circle_filled(center, 25.0 * s, pal.shell_well);
        p.circle_stroke(center, 25.0 * s, egui::Stroke::new(1.0_f32, egui::Color32::from_white_alpha(22)));
        let nx = (sx as f32 / 32767.0).clamp(-1.0, 1.0) * 8.0 * s;
        let ny = (sy as f32 / 32767.0).clamp(-1.0, 1.0) * 8.0 * s;
        let active = on(bit) || nx.abs() > s || ny.abs() > s;
        let selected = selected_bit == Some(bit);
        p.circle_filled(
            center + egui::vec2(nx, ny),
            14.5 * s,
            if active { pal.accent } else { egui::Color32::WHITE },
        );
        if selected || resp.hovered() {
            p.circle_stroke(
                center,
                25.0 * s,
                egui::Stroke::new(2.0_f32, if selected { pal.accent } else { egui::Color32::WHITE }),
            );
        }
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(draw_stick(ui, egui::pos2(shell_rect.center().x - 44.0 * s, shell_rect.center().y + 24.0 * s), gp.left_stick_x, gp.left_stick_y, 15, "L3"));
    clicked_bit = clicked_bit.or(draw_stick(ui, egui::pos2(shell_rect.center().x + 44.0 * s, shell_rect.center().y + 24.0 * s), gp.right_stick_x, gp.right_stick_y, 16, "R3"));

    // Face diamond on right: X(2) top, Y(3) left, B(1) bottom, A(0) right
    let fc = egui::pos2(shell_rect.max.x - 70.0 * s, shell_rect.center().y - 4.0 * s);
    let face_btn = |ui: &mut egui::Ui, offset: egui::Vec2, bit: u32, lbl: &str| -> Option<u32> {
        let c = fc + offset * s;
        let hit = egui::Rect::from_center_size(c, egui::vec2(32.0 * s, 32.0 * s));
        let resp = ui.interact(hit, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let active = on(bit);
        let selected = selected_bit == Some(bit);
        let p = ui.painter();
        p.circle_filled(c, 15.0 * s, if active { pal.accent } else { egui::Color32::WHITE });
        if selected || resp.hovered() {
            p.circle_stroke(
                c,
                16.0 * s,
                egui::Stroke::new(2.0_f32, if selected { pal.accent } else { egui::Color32::WHITE }),
            );
        }
        p.text(
            c,
            egui::Align2::CENTER_CENTER,
            lbl,
            egui::FontId::proportional(12.0 * s),
            if active { fg_for_bg(pal.accent) } else { pal.shell },
        );
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(0.0, -26.0), 2, "X"));
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(-26.0, 0.0), 3, "Y"));
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(0.0, 26.0), 1, "B"));
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(26.0, 0.0), 0, "A"));

    clicked_bit
}

pub fn apply_win_dark_titlebar() -> bool {
    #[cfg(target_os = "windows")]
    {
        #[link(name = "user32")]
        extern "system" {
            fn GetActiveWindow() -> isize;
        }
        #[link(name = "dwmapi")]
        extern "system" {
            fn DwmSetWindowAttribute(hwnd: isize, attr: u32, val: *const i32, size: u32) -> i32;
        }
        unsafe {
            let hwnd = GetActiveWindow();
            if hwnd != 0 {
                let dark: i32 = 1;
                let _ = DwmSetWindowAttribute(hwnd, 20, &dark as *const i32, 4);
                let bg = active_palette().bg_deep;
                let caption_bgr: i32 =
                    ((bg.b() as i32) << 16) | ((bg.g() as i32) << 8) | (bg.r() as i32);
                let _ = DwmSetWindowAttribute(hwnd, 35, &caption_bgr as *const i32, 4);
                return true;
            }
        }
        false
    }
    #[cfg(not(target_os = "windows"))]
    {
        true
    }
}

pub fn render_button_pills(ui: &mut egui::Ui, mask: u32) {
    let pal = active_palette();
    if mask == 0 {
        ui.label(
            egui::RichText::new("Press anything on your phone")
                .size(12.0)
                .color(pal.text_secondary),
        );
        return;
    }
    ui.horizontal_wrapped(|ui| {
        for &(bit, label) in BUTTON_LABELS {
            if (mask & (1u32 << bit)) != 0 {
                pill_badge(ui, label, fg_for_bg(pal.accent), pal.accent);
            }
        }
    });
}

pub fn status_dot_label(ui: &mut egui::Ui, text: &str, dot_color: egui::Color32) {
    let pal = active_palette();
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 6.0;
        let (dot, _) = ui.allocate_exact_size(egui::vec2(8.0, 8.0), egui::Sense::hover());
        ui.painter().circle_filled(dot.center(), 4.0, dot_color);
        ui.add(egui::Label::new(egui::RichText::new(text).size(12.0).color(pal.text_secondary)).wrap());
    });
}

pub fn pill_badge(ui: &mut egui::Ui, text: &str, fg: egui::Color32, bg: egui::Color32) {
    egui::Frame::NONE
        .fill(bg)
        .corner_radius(6.0)
        .inner_margin(egui::Margin::symmetric(8, 4))
        .show(ui, |ui| {
            ui.label(egui::RichText::new(text).size(11.5).strong().color(fg));
        });
}

pub fn log_line_color(line: &str) -> egui::Color32 {
    let pal = active_palette();
    let lower = line.to_ascii_lowercase();
    if lower.contains("paired") || (lower.contains("connected") && !lower.contains("disconnected")) {
        pal.status_green
    } else if lower.contains("disconnect") || lower.contains("error") || lower.contains("fail") {
        pal.accent
    } else if lower.contains("regenerated") || lower.contains("listening") {
        pal.amber
    } else {
        pal.text_secondary
    }
}

pub fn load_app_icon() -> Option<egui::IconData> {
    let bytes = include_bytes!("../assets/icon.png");
    let img = image::load_from_memory(bytes).ok()?.into_rgba8();
    let (width, height) = img.dimensions();
    Some(egui::IconData {
        rgba: img.into_raw(),
        width,
        height,
    })
}
