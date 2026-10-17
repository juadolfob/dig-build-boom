//! The in-game HUD and screens: health, ammo, tools, blocks and palette, kill feed, damage flash,
//! respawn countdown with weapon choice, and team and weapon menus.

use egui::{Align2, Color32, RichText, Stroke, vec2};
use webspades_proto::KillCause;
use webspades_sim::tools::{Tool, Weapon};

use crate::session::{Life, Session};
use crate::visuals::{palette, team_colour};

/// Something the player chose on the HUD.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum HudAction {
    ChooseTeam(u8),
    ChooseWeapon(Weapon),
    SetColour(u32),
}

/// HUD state kept by the app between frames.
#[derive(Debug, Default)]
pub struct HudState {
    /// Selected palette cell (row, column).
    pub palette: (usize, usize),
    pub team_menu: bool,
    pub weapon_menu: bool,
}

impl HudState {
    /// Move the palette selection and return the new colour.
    pub fn move_palette(&mut self, rows: i32, cols: i32) -> u32 {
        self.palette.0 = (self.palette.0 as i32 + rows).rem_euclid(8) as usize;
        self.palette.1 = (self.palette.1 as i32 + cols).rem_euclid(8) as usize;
        palette()[self.palette.0][self.palette.1]
    }
}

fn colour32(rgb: u32) -> Color32 {
    Color32::from_rgb((rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8)
}

fn cause_text(cause: KillCause) -> String {
    match cause {
        KillCause::Weapon(w) => Weapon::from_u8(w).name().to_owned(),
        KillCause::Headshot(w) => format!("{} headshot", Weapon::from_u8(w).name()),
        KillCause::Spade => "spade".into(),
        KillCause::Fall => "fell".into(),
        KillCause::TeamChange => "changed team".into(),
    }
}

fn shadowed(text: impl Into<String>, size: f32, colour: Color32) -> RichText {
    RichText::new(text).size(size).color(colour).strong()
}

/// Draw the HUD. Returns choices the player made this frame.
pub fn draw(ctx: &egui::Context, session: &Session, state: &mut HudState) -> Vec<HudAction> {
    let mut actions = Vec::new();
    let screen = ctx.content_rect();

    // Damage flash.
    if session.flash > 0.0 {
        ctx.layer_painter(egui::LayerId::background()).rect_filled(
            screen,
            0.0,
            Color32::from_rgba_unmultiplied(200, 20, 20, (session.flash * 110.0) as u8),
        );
    }

    // Kill feed, top right.
    egui::Area::new(egui::Id::unique("killfeed"))
        .anchor(Align2::RIGHT_TOP, [-12.0, 12.0])
        .show(ctx, |ui| {
            for k in &session.kill_feed {
                ui.horizontal(|ui| {
                    if let Some((name, team)) = &k.killer {
                        ui.label(shadowed(name, 14.0, colour32(team_colour(*team))));
                    }
                    ui.label(shadowed(
                        format!("[{}]", cause_text(k.cause)),
                        13.0,
                        Color32::LIGHT_GRAY,
                    ));
                    let (name, team) = &k.victim;
                    ui.label(shadowed(name, 14.0, colour32(team_colour(*team))));
                });
            }
        });

    match session.life {
        Life::Alive => alive_hud(ctx, session, state, &mut actions),
        Life::Dead { respawn_in } => {
            egui::Window::new("You died")
                .anchor(Align2::CENTER_CENTER, [0.0, 0.0])
                .collapsible(false)
                .resizable(false)
                .show(ctx, |ui| {
                    ui.label(shadowed(
                        format!("Respawning in {}", respawn_in.ceil() as u32),
                        22.0,
                        Color32::WHITE,
                    ));
                    ui.label("Weapon for your next life (keys 1–3):");
                    weapon_buttons(ui, session.next_weapon, &mut actions);
                });
        }
        Life::Waiting => {}
    }

    if state.team_menu {
        let mut counts = [0usize; 2];
        counts[session.team as usize & 1] += 1;
        for r in session.remotes.values() {
            counts[r.team as usize & 1] += 1;
        }
        let mut open = true;
        egui::Window::new("Choose team")
            .anchor(Align2::CENTER_CENTER, [0.0, 0.0])
            .collapsible(false)
            .resizable(false)
            .open(&mut open)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    for (team, name) in [(0u8, "Blue"), (1u8, "Green")] {
                        let text = shadowed(
                            format!("{name} ({})", counts[team as usize]),
                            18.0,
                            colour32(team_colour(team)),
                        );
                        if ui
                            .add(egui::Button::new(text).selected(session.team == team))
                            .clicked()
                        {
                            actions.push(HudAction::ChooseTeam(team));
                        }
                    }
                });
            });
        state.team_menu = open
            && !actions
                .iter()
                .any(|a| matches!(a, HudAction::ChooseTeam(_)));
    }
    if state.weapon_menu {
        let mut open = true;
        egui::Window::new("Choose weapon")
            .anchor(Align2::CENTER_CENTER, [0.0, 0.0])
            .collapsible(false)
            .resizable(false)
            .open(&mut open)
            .show(ctx, |ui| {
                ui.label("Used from your next life.");
                weapon_buttons(ui, session.next_weapon, &mut actions);
            });
        state.weapon_menu = open
            && !actions
                .iter()
                .any(|a| matches!(a, HudAction::ChooseWeapon(_)));
    }
    actions
}

fn weapon_buttons(ui: &mut egui::Ui, current: Weapon, actions: &mut Vec<HudAction>) {
    ui.horizontal(|ui| {
        for (i, w) in Weapon::ALL.into_iter().enumerate() {
            let text = RichText::new(format!("{} {}", i + 1, w.name())).size(16.0);
            if ui
                .add(egui::Button::new(text).selected(w == current))
                .clicked()
            {
                actions.push(HudAction::ChooseWeapon(w));
            }
        }
    });
}

fn alive_hud(ctx: &egui::Context, s: &Session, state: &mut HudState, actions: &mut Vec<HudAction>) {
    // Health, bottom left.
    let health_colour = if s.health > 50 {
        Color32::WHITE
    } else if s.health > 25 {
        Color32::from_rgb(255, 200, 80)
    } else {
        Color32::from_rgb(255, 90, 80)
    };
    egui::Area::new(egui::Id::unique("health"))
        .anchor(Align2::LEFT_BOTTOM, [16.0, -16.0])
        .show(ctx, |ui| {
            ui.label(shadowed(format!("{} HP", s.health), 30.0, health_colour));
        });

    // Tool bar, bottom centre.
    let tools = &s.tools;
    egui::Area::new(egui::Id::unique("toolbar"))
        .anchor(Align2::CENTER_BOTTOM, [0.0, -16.0])
        .show(ctx, |ui| {
            ui.horizontal(|ui| {
                for (i, (tool, name)) in [
                    (Tool::Spade, "Spade".to_owned()),
                    (Tool::Block, "Blocks".to_owned()),
                    (Tool::Gun, tools.weapon.name().to_owned()),
                ]
                .into_iter()
                .enumerate()
                {
                    let colour = if tool == tools.tool {
                        Color32::WHITE
                    } else {
                        Color32::from_white_alpha(110)
                    };
                    ui.label(shadowed(format!("{} {name}", i + 1), 16.0, colour));
                    ui.add_space(10.0);
                }
            });
        });

    // Ammo or blocks, bottom right.
    egui::Area::new(egui::Id::unique("ammo"))
        .anchor(Align2::RIGHT_BOTTOM, [-16.0, -16.0])
        .show(ctx, |ui| match tools.tool {
            Tool::Gun => {
                let text = if tools.reloading() {
                    format!("{} / {}  reloading", tools.magazine, tools.reserve)
                } else {
                    format!("{} / {}", tools.magazine, tools.reserve)
                };
                let colour = if tools.magazine == 0 {
                    Color32::from_rgb(255, 90, 80)
                } else {
                    Color32::WHITE
                };
                ui.label(shadowed(text, 28.0, colour));
            }
            Tool::Block => {
                ui.vertical(|ui| {
                    let cell = 16.0;
                    let pal = palette();
                    for (r, row) in pal.iter().enumerate() {
                        ui.horizontal(|ui| {
                            ui.spacing_mut().item_spacing = vec2(1.0, 1.0);
                            for (c, rgb) in row.iter().enumerate() {
                                let (rect, response) =
                                    ui.allocate_exact_size(vec2(cell, cell), egui::Sense::click());
                                ui.painter().rect_filled(rect, 1.0, colour32(*rgb));
                                if state.palette == (r, c) {
                                    ui.painter().rect_stroke(
                                        rect,
                                        1.0,
                                        Stroke::new(2.0, Color32::WHITE),
                                        egui::StrokeKind::Outside,
                                    );
                                }
                                if response.clicked() {
                                    state.palette = (r, c);
                                    actions.push(HudAction::SetColour(*rgb));
                                }
                            }
                        });
                    }
                    ui.add_space(6.0);
                    ui.horizontal(|ui| {
                        let (rect, _) =
                            ui.allocate_exact_size(vec2(22.0, 22.0), egui::Sense::hover());
                        ui.painter().rect_filled(rect, 2.0, colour32(tools.colour));
                        ui.label(shadowed(
                            format!("{} blocks", tools.blocks),
                            22.0,
                            Color32::WHITE,
                        ));
                    });
                });
            }
            Tool::Spade => {
                ui.label(shadowed(
                    format!("{} blocks", tools.blocks),
                    18.0,
                    Color32::from_white_alpha(180),
                ));
            }
        });

    // Crosshair.
    let painter = ctx.layer_painter(egui::LayerId::new(
        egui::Order::Foreground,
        egui::Id::unique("crosshair"),
    ));
    let c = ctx.content_rect().center();
    let stroke = Stroke::new(2.0, Color32::WHITE);
    painter.line_segment([c - vec2(8.0, 0.0), c + vec2(8.0, 0.0)], stroke);
    painter.line_segment([c - vec2(0.0, 8.0), c + vec2(0.0, 8.0)], stroke);
}
