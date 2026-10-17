//! The application: window, event loop, input, menus and the per-frame update.

use std::collections::HashSet;
use std::sync::Arc;

use glam::Vec3;
use web_time::Instant;
use webspades_proto::{ClientMsg, PROTOCOL_VERSION, Reject};
use webspades_sim::movement::{MoveInput, TICK};
use webspades_sim::ray::view_direction;
use webspades_sim::tools::{Tool, ToolInput, Weapon};
use webspades_sim::{Block, BlockPos};
use winit::application::ApplicationHandler;
use winit::event::{DeviceEvent, DeviceId, ElementState, KeyEvent, MouseButton, WindowEvent};
use winit::event_loop::{ActiveEventLoop, EventLoop, EventLoopProxy};
use winit::keyboard::PhysicalKey;
use winit::window::{CursorGrabMode, Window, WindowId};

use crate::hud::{self, HudAction, HudState};
use crate::mesher::Mesher;
use crate::net::{Address, Connection, NetEvent};
use crate::platform::{self, Lookup, Storage};
use crate::render::{Frame, Renderer};
use crate::session::{Life, Phase, Session};
use crate::settings::{Action, RADIANS_PER_PIXEL, Settings};
use crate::visuals;

/// Most fixed ticks simulated in one frame (avoids a spiral after a long stall).
const MAX_TICKS_PER_FRAME: u32 = 8;

pub enum UserEvent {
    Graphics(Result<Renderer, String>),
}

impl std::fmt::Debug for UserEvent {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("UserEvent")
    }
}

/// Start the client. On the web this returns immediately and the browser drives the loop.
pub fn run() {
    let event_loop = EventLoop::<UserEvent>::with_user_event()
        .build()
        .expect("event loop");
    let app = App::new(event_loop.create_proxy());
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut app = app;
        if let Err(e) = event_loop.run_app(&mut app) {
            eprintln!("error: {e}");
        }
    }
    #[cfg(target_arch = "wasm32")]
    {
        use winit::platform::web::EventLoopExtWebSys;
        event_loop.spawn_app(app);
    }
}

#[derive(Debug)]
struct Game {
    session: Session,
    conn: Connection,
    lookup: Option<Lookup>,
    status: Option<String>,
}

#[derive(Debug, Default)]
struct Ui {
    name: String,
    server: String,
    cert_hash: String,
    error: Option<String>,
    menu_open: bool,
    show_settings: bool,
    show_controls: bool,
    rebinding: Option<Action>,
    ctrl_warning_shown: bool,
    import_path: String,
    import_result: Option<String>,
    join_offer: bool,
}

struct App {
    proxy: EventLoopProxy<UserEvent>,
    window: Option<Arc<Window>>,
    renderer: Option<Renderer>,
    egui_ctx: egui::Context,
    egui_state: Option<egui_winit::State>,
    settings: Settings,
    storage: Storage,
    ui: Ui,
    game: Option<Game>,
    mesher: Mesher,
    held: HashSet<String>,
    yaw: f32,
    pitch: f32,
    grabbed: bool,
    last_frame: Instant,
    accumulator: f32,
    fps: f32,
    /// Tool the player has selected.
    tool: Tool,
    hud: HudState,
    /// Held-tool kick after firing, 0-1.
    kick: f32,
}

impl App {
    fn new(proxy: EventLoopProxy<UserEvent>) -> Self {
        let (settings, storage) = platform::load_settings();
        let server_param = platform::url_param("server");
        let ui = Ui {
            name: if settings.name.is_empty() {
                format!(
                    "Deuce{}",
                    (web_time::SystemTime::now()
                        .duration_since(web_time::UNIX_EPOCH)
                        .map(|d| d.subsec_millis())
                        .unwrap_or(0))
                        % 1000
                )
            } else {
                settings.name.clone()
            },
            server: server_param
                .clone()
                .unwrap_or_else(|| settings.server.clone()),
            cert_hash: platform::url_param("certhash").unwrap_or_default(),
            join_offer: server_param.is_some(),
            error: (storage == Storage::Unavailable && platform::is_web())
                .then(|| "Browser storage is blocked: settings won't be saved.".to_owned()),
            ..Default::default()
        };
        Self {
            proxy,
            window: None,
            renderer: None,
            egui_ctx: egui::Context::default(),
            egui_state: None,
            settings,
            storage,
            ui,
            game: None,
            mesher: Mesher::new(),
            held: HashSet::new(),
            yaw: 0.0,
            pitch: 0.0,
            grabbed: false,
            last_frame: Instant::now(),
            accumulator: 0.0,
            fps: 0.0,
            tool: Tool::Gun,
            hud: HudState::default(),
            kick: 0.0,
        }
    }

    fn save_settings(&mut self) {
        if self.storage == Storage::Available {
            platform::save_settings(&self.settings);
        }
    }

    fn connect(&mut self) {
        let hash = (!self.ui.cert_hash.trim().is_empty()).then_some(self.ui.cert_hash.as_str());
        let address = match Address::parse(&self.ui.server, hash) {
            Ok(a) => a,
            Err(e) => {
                self.ui.error = Some(e);
                return;
            }
        };
        let Some(name) = webspades_proto::validate_name(&self.ui.name) else {
            self.ui.error = Some("Names are 1–20 characters with no control characters.".into());
            return;
        };
        self.settings.name = name.clone();
        self.settings.server = self.ui.server.trim().to_owned();
        self.save_settings();
        if let Some(r) = &mut self.renderer {
            r.clear_chunks();
        }
        self.mesher.clear();
        self.ui.error = None;
        self.ui.menu_open = false;
        self.ui.join_offer = false;
        self.game = Some(Game {
            session: Session::new(&name),
            conn: Connection::open(address),
            lookup: None,
            status: None,
        });
    }

    fn disconnect(&mut self, reason: Option<String>) {
        self.game = None;
        self.ui.error = reason;
        self.ui.menu_open = false;
        self.release_mouse();
        if let Some(r) = &mut self.renderer {
            r.clear_chunks();
        }
        self.mesher.clear();
        platform::set_leave_guard(false);
    }

    fn grab_mouse(&mut self) {
        let Some(window) = &self.window else { return };
        let ok = window
            .set_cursor_grab(CursorGrabMode::Locked)
            .or_else(|_| window.set_cursor_grab(CursorGrabMode::Confined))
            .is_ok();
        window.set_cursor_visible(false);
        self.grabbed = ok;
        if platform::is_web() && platform::keyboard_lock_supported() {
            platform::request_fullscreen_and_lock();
        }
    }

    fn release_mouse(&mut self) {
        if let Some(window) = &self.window {
            let _ = window.set_cursor_grab(CursorGrabMode::None);
            window.set_cursor_visible(true);
        }
        self.grabbed = false;
        self.held.clear();
    }

    fn playing(&self) -> bool {
        self.game
            .as_ref()
            .is_some_and(|g| g.session.phase == Phase::Playing)
    }

    fn move_input(&self) -> MoveInput {
        let locked = platform::shortcuts_locked();
        let on = |a: Action| self.grabbed && self.held.contains(&self.settings.binding(a, locked));
        MoveInput {
            forward: on(Action::Forward),
            back: on(Action::Back),
            left: on(Action::Left),
            right: on(Action::Right),
            jump: on(Action::Jump),
            crouch: on(Action::Crouch),
            sprint: on(Action::Sprint),
            sneak: on(Action::Sneak),
            aim: on(Action::Aim) && self.tool == Tool::Gun,
            yaw: self.yaw,
            pitch: self.pitch,
        }
    }

    fn tool_input(&self) -> ToolInput {
        let locked = platform::shortcuts_locked();
        let on = |a: Action| self.grabbed && self.held.contains(&self.settings.binding(a, locked));
        ToolInput {
            tool: self.tool,
            primary: on(Action::Use),
            secondary: on(Action::Aim),
            reload: on(Action::Reload),
            fine: on(Action::Sprint) || on(Action::FinePlace),
            crouch: on(Action::Crouch),
        }
    }

    fn press(&mut self, name: String, pressed: bool) {
        if pressed {
            if let Some(action) = self.ui.rebinding.take() {
                self.settings.rebind(action, &name);
                self.save_settings();
                return;
            }
            let locked = platform::shortcuts_locked();
            let triggered: Vec<Action> = Action::ALL
                .into_iter()
                .filter(|a| self.settings.binding(*a, locked) == name)
                .collect();
            if !self.held.contains(&name) {
                for action in triggered {
                    self.trigger(action);
                }
            }
            self.held.insert(name);
        } else {
            self.held.remove(&name);
        }
    }

    /// One-shot actions on key press.
    fn trigger(&mut self, action: Action) {
        let dead = self
            .game
            .as_ref()
            .is_some_and(|g| matches!(g.session.life, Life::Dead { .. }));
        let mut send = None;
        match action {
            Action::Spade | Action::Blocks | Action::Gun if dead => {
                let weapon = match action {
                    Action::Spade => Weapon::Rifle,
                    Action::Blocks => Weapon::Smg,
                    _ => Weapon::Shotgun,
                };
                send = Some(ClientMsg::ChooseWeapon {
                    weapon: weapon.to_u8(),
                });
            }
            Action::Spade => self.tool = Tool::Spade,
            Action::Blocks => self.tool = Tool::Block,
            Action::Gun => self.tool = Tool::Gun,
            Action::PickColour => send = Some(ClientMsg::PickColour),
            Action::PaletteLeft
            | Action::PaletteRight
            | Action::PaletteUp
            | Action::PaletteDown => {
                let (rows, cols) = match action {
                    Action::PaletteLeft => (0, -1),
                    Action::PaletteRight => (0, 1),
                    Action::PaletteUp => (-1, 0),
                    _ => (1, 0),
                };
                let rgb = self.hud.move_palette(rows, cols);
                send = Some(ClientMsg::SetColour { rgb });
            }
            Action::TeamMenu => {
                self.hud.team_menu = !self.hud.team_menu;
                self.release_mouse();
            }
            Action::WeaponMenu => {
                self.hud.weapon_menu = !self.hud.weapon_menu;
                self.release_mouse();
            }
            _ => {}
        }
        if let (Some(msg), Some(game)) = (send, &mut self.game) {
            game.session.send(msg);
        }
    }

    fn apply_hud(&mut self, actions: Vec<HudAction>) {
        let Some(game) = &mut self.game else { return };
        for action in actions {
            game.session.send(match action {
                HudAction::ChooseTeam(team) => ClientMsg::ChooseTeam { team },
                HudAction::ChooseWeapon(w) => ClientMsg::ChooseWeapon { weapon: w.to_u8() },
                HudAction::SetColour(rgb) => ClientMsg::SetColour { rgb },
            });
        }
    }

    fn update(&mut self, dt: f32) {
        let input = self.move_input();
        let tools = self.tool_input();
        let Some(game) = &mut self.game else { return };

        let mut closed = None;
        for event in game.conn.poll() {
            match event {
                NetEvent::Message(m) => game.session.handle(m),
                NetEvent::Closed(reason) => closed = Some(reason),
            }
        }
        if let Phase::Rejected(reject) = game.session.phase.clone() {
            if let Reject::VersionMismatch { expected } = reject {
                if expected > PROTOCOL_VERSION && platform::reload_for_version(expected) {
                    return;
                }
                let msg = if expected > PROTOCOL_VERSION {
                    format!(
                        "The server runs a newer version (protocol {expected}, you have {PROTOCOL_VERSION}). Reload the page or update the client."
                    )
                } else {
                    format!(
                        "The server runs an older version (protocol {expected}, you have {PROTOCOL_VERSION})."
                    )
                };
                return self.disconnect(Some(msg));
            }
            return self.disconnect(Some(format!("The server refused to join: {reject}.")));
        }
        if let Some(reason) = closed {
            return self.disconnect(Some(format!("Disconnected: {reason}")));
        }

        // Map cache.
        if let Phase::NeedMapStatus(hash) = &game.session.phase {
            let lookup = game
                .lookup
                .get_or_insert_with(|| platform::cache_lookup(&hash.to_hex()));
            if let Some(bytes) = lookup.poll() {
                game.session.map_status(bytes.as_deref());
                game.lookup = None;
            }
        }
        if let Some((hash, bytes)) = game.session.take_map_to_cache() {
            platform::cache_store(&hash.to_hex(), bytes);
        }

        // Fixed-rate prediction.
        self.accumulator = (self.accumulator + dt).min(TICK * MAX_TICKS_PER_FRAME as f32);
        while self.accumulator >= TICK {
            game.session.fixed_tick(input, tools);
            self.accumulator -= TICK;
        }
        let recoil = game.session.take_recoil();
        if recoil != [0.0, 0.0] {
            self.pitch = (self.pitch + recoil[0]).clamp(-1.55, 1.55);
            self.yaw = (self.yaw + recoil[1]).rem_euclid(std::f32::consts::TAU);
            self.kick = 1.0;
        }
        self.kick = (self.kick - dt * 8.0).max(0.0);
        game.session.advance(dt);
        for msg in game.session.take_outbox() {
            game.conn.send(&msg);
        }

        // Meshing.
        let dirty = game.session.take_dirty();
        if let Some(world) = &game.session.world {
            let session = &game.session;
            let damage = |p: BlockPos| session.damage_at(p);
            self.mesher.request(world, dirty, &damage);
            let done = self.mesher.finished(world, &damage);
            if let Some(r) = &mut self.renderer {
                for (pos, mesh) in done {
                    r.upload_chunk(pos, &mesh);
                }
            }
        }

        game.status = match &game.session.phase {
            Phase::Handshake => Some("Connecting…".into()),
            Phase::NeedMapStatus(_) => Some("Checking the map cache…".into()),
            Phase::Loading { chunks } => Some(format!("Loading the map… {chunks} chunks")),
            Phase::Playing if !game.session.loading_done() => {
                Some("Loading the rest of the map…".into())
            }
            _ => None,
        };
        platform::set_leave_guard(game.session.phase == Phase::Playing);
    }

    fn frame(&self) -> Option<Frame> {
        let game = self.game.as_ref()?;
        let session = &game.session;
        let world = session.world.as_ref()?;
        if session.phase != Phase::Playing {
            return None;
        }
        let eye = session.eye();
        let underwater = world.block(BlockPos::containing(eye)) == Block::Water;
        let p = session.params();
        let boxes = visuals::player_boxes(&session.remote_views(), p);
        let mut lines = visuals::tracer_lines(&session.tracers);
        let mut view_boxes = Vec::new();
        if session.alive() {
            let tools = &session.tools;
            if self.tool == Tool::Block {
                let fine = self.tool_input().fine;
                let cells = visuals::placement_cells(
                    world,
                    session.body.eye(p),
                    view_direction(self.yaw, self.pitch),
                    fine,
                );
                lines.extend(visuals::outline(&cells, [1.0, 1.0, 1.0, 0.8]));
            }
            view_boxes = visuals::held_tool(self.tool, tools.weapon, tools.colour, self.kick);
        }
        Some(Frame {
            eye: Vec3::from(eye),
            yaw: self.yaw,
            pitch: self.pitch,
            fov_degrees: self.settings.fov,
            fog_rgb: session.fog,
            underwater,
            boxes,
            lines,
            view_boxes,
        })
    }

    fn ui(&mut self, ctx: &egui::Context) {
        let in_game = self.game.is_some();
        let playing = self.playing();

        if !in_game {
            self.connect_window(ctx);
        }
        if let Some(game) = &self.game
            && let Some(status) = &game.status
        {
            egui::Area::new(egui::Id::unique("status"))
                .anchor(egui::Align2::CENTER_TOP, [0.0, 16.0])
                .show(ctx, |ui| {
                    ui.label(
                        egui::RichText::new(status)
                            .size(18.0)
                            .color(egui::Color32::WHITE),
                    );
                });
        }
        if playing {
            let actions = match &self.game {
                Some(game) => hud::draw(ctx, &game.session, &mut self.hud),
                None => Vec::new(),
            };
            self.apply_hud(actions);
        }
        if playing
            && !self.grabbed
            && !self.ui.menu_open
            && !self.hud.team_menu
            && !self.hud.weapon_menu
        {
            egui::Area::new(egui::Id::unique("click"))
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .show(ctx, |ui| {
                    ui.label(
                        egui::RichText::new("Click to play")
                            .size(28.0)
                            .color(egui::Color32::WHITE),
                    );
                });
        }
        if playing && self.grabbed {
            let painter = ctx.layer_painter(egui::LayerId::new(
                egui::Order::Foreground,
                egui::Id::unique("fps"),
            ));
            painter.text(
                ctx.content_rect().left_top() + egui::vec2(8.0, 8.0),
                egui::Align2::LEFT_TOP,
                format!("{:.0} fps", self.fps),
                egui::FontId::monospace(12.0),
                egui::Color32::from_white_alpha(160),
            );
        }
        if in_game && self.ui.menu_open {
            self.escape_menu(ctx);
        }
        if self.ui.show_settings {
            self.settings_window(ctx);
        }
        if self.ui.show_controls {
            self.controls_window(ctx);
        }
        // Ctrl+W warning (web without keyboard lock).
        let locked = platform::shortcuts_locked();
        if playing
            && platform::is_web()
            && !locked
            && self.settings.crouch_on_ctrl(false)
            && !self.ui.ctrl_warning_shown
        {
            egui::Window::new("Ctrl can close this tab")
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .collapsible(false)
                .resizable(false)
                .show(ctx, |ui| {
                    ui.label("Crouch is bound to Ctrl, but this browser can't stop Ctrl+W from closing the tab.");
                    ui.horizontal(|ui| {
                        if ui.button("Use C for crouch").clicked() {
                            self.settings.rebind(Action::Crouch, "KeyC");
                            self.save_settings();
                            self.ui.ctrl_warning_shown = true;
                        }
                        if ui.button("Keep Ctrl").clicked() {
                            self.ui.ctrl_warning_shown = true;
                        }
                    });
                });
        }
    }

    fn connect_window(&mut self, ctx: &egui::Context) {
        egui::Window::new("WebSpades")
            .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
            .collapsible(false)
            .resizable(false)
            .show(ctx, |ui| {
                if self.ui.join_offer {
                    ui.heading(format!("Join {}?", self.ui.server));
                    ui.add_space(4.0);
                }
                egui::Grid::new("connect").num_columns(2).show(ui, |ui| {
                    ui.label("Name");
                    ui.text_edit_singleline(&mut self.ui.name);
                    ui.end_row();
                    ui.label("Server");
                    ui.add(
                        egui::TextEdit::singleline(&mut self.ui.server)
                            .hint_text("ws://localhost:32887"),
                    );
                    ui.end_row();
                    ui.label("Certificate hash");
                    ui.add(
                        egui::TextEdit::singleline(&mut self.ui.cert_hash)
                            .hint_text("only for https:// (WebTransport)"),
                    );
                    ui.end_row();
                });
                ui.add_space(6.0);
                ui.horizontal(|ui| {
                    if ui.button(egui::RichText::new("Join").strong()).clicked() {
                        self.connect();
                    }
                    if ui.button("Settings").clicked() {
                        self.ui.show_settings = true;
                    }
                    if ui.button("Controls").clicked() {
                        self.ui.show_controls = true;
                    }
                });
                if let Some(e) = &self.ui.error {
                    ui.add_space(6.0);
                    ui.colored_label(egui::Color32::from_rgb(255, 120, 100), e);
                }
                if let Some(r) = &self.renderer {
                    ui.add_space(6.0);
                    ui.weak(format!("Graphics: {} · build {}", r.backend, build_id()));
                }
            });
    }

    fn escape_menu(&mut self, ctx: &egui::Context) {
        egui::Window::new("Menu")
            .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
            .collapsible(false)
            .resizable(false)
            .show(ctx, |ui| {
                if ui.button("Resume").clicked() {
                    self.ui.menu_open = false;
                }
                if ui.button("Settings").clicked() {
                    self.ui.show_settings = true;
                }
                if ui.button("Controls").clicked() {
                    self.ui.show_controls = true;
                }
                if ui.button("Disconnect").clicked() {
                    self.disconnect(None);
                }
            });
    }

    fn settings_window(&mut self, ctx: &egui::Context) {
        let mut open = true;
        let before = self.settings.clone();
        egui::Window::new("Settings")
            .open(&mut open)
            .show(ctx, |ui| {
                egui::Grid::new("settings").num_columns(2).show(ui, |ui| {
                    ui.label("Mouse sensitivity");
                    ui.add(
                        egui::Slider::new(&mut self.settings.mouse_sensitivity, 0.1..=20.0)
                            .logarithmic(true),
                    );
                    ui.end_row();
                    ui.label("Invert mouse Y");
                    ui.checkbox(&mut self.settings.invert_y, "");
                    ui.end_row();
                    ui.label("Field of view");
                    ui.add(egui::Slider::new(&mut self.settings.fov, 60.0..=110.0).suffix("°"));
                    ui.end_row();
                    ui.label("Volume");
                    ui.add(egui::Slider::new(&mut self.settings.volume, 0.0..=1.0));
                    ui.end_row();
                    ui.label("Vertical sync");
                    ui.checkbox(&mut self.settings.vsync, "");
                    ui.end_row();
                    ui.label("Automatic resolution");
                    ui.checkbox(
                        &mut self.settings.resolution_scaling,
                        "lower resolution when the frame rate drops",
                    );
                    ui.end_row();
                });
                if let Some(r) = &self.renderer {
                    ui.weak(format!("Render scale: {:.0}%", r.scaler.scale * 100.0));
                }
                if !platform::is_web() {
                    ui.separator();
                    ui.label("Import from BetterSpades (config.ini)");
                    ui.horizontal(|ui| {
                        ui.text_edit_singleline(&mut self.ui.import_path);
                        if ui.button("Import").clicked() {
                            self.ui.import_result =
                                Some(match std::fs::read_to_string(self.ui.import_path.trim()) {
                                    Ok(text) => format!(
                                        "Imported {} settings.",
                                        self.settings.import_betterspades(&text)
                                    ),
                                    Err(e) => format!("Could not read the file: {e}"),
                                });
                        }
                    });
                    if let Some(r) = &self.ui.import_result {
                        ui.label(r);
                    }
                }
                if self.storage == Storage::Unavailable {
                    ui.colored_label(
                        egui::Color32::YELLOW,
                        "Settings can't be saved here (storage blocked).",
                    );
                }
            });
        self.ui.show_settings = open;
        if self.settings != before {
            self.save_settings();
            if let Some(r) = &mut self.renderer {
                r.set_vsync(self.settings.vsync);
            }
        }
    }

    fn controls_window(&mut self, ctx: &egui::Context) {
        let mut open = true;
        let locked = platform::shortcuts_locked();
        egui::Window::new("Controls")
            .open(&mut open)
            .show(ctx, |ui| {
                egui::Grid::new("controls").num_columns(2).show(ui, |ui| {
                    for action in Action::ALL {
                        ui.label(action.label());
                        let text = if self.ui.rebinding == Some(action) {
                            "press a key…".to_owned()
                        } else {
                            self.settings.binding(action, locked)
                        };
                        if ui.button(text).clicked() {
                            self.ui.rebinding = Some(action);
                        }
                        ui.end_row();
                    }
                });
                for (input, actions) in self.settings.conflicts(locked) {
                    let names: Vec<&str> = actions.iter().map(|a| a.label()).collect();
                    ui.colored_label(
                        egui::Color32::YELLOW,
                        format!("{input} is bound to {}", names.join(" and ")),
                    );
                }
                if ui.button("Reset to defaults").clicked() {
                    self.settings.bindings.clear();
                    self.save_settings();
                }
            });
        self.ui.show_controls = open;
        if !open {
            self.ui.rebinding = None;
        }
    }

    fn redraw(&mut self) {
        // egui must not run before the renderer exists, or its first texture uploads are lost.
        if self.renderer.is_none() {
            return;
        }
        let now = Instant::now();
        let dt = (now - self.last_frame).as_secs_f32();
        self.last_frame = now;
        self.fps += (1.0 / dt.max(1e-4) - self.fps) * 0.05;

        #[cfg(target_arch = "wasm32")]
        if self.grabbed && !crate::web::glue::pointer_locked() {
            // The browser released the mouse (usually Escape).
            self.release_mouse();
            self.ui.menu_open = self.game.is_some();
        }

        self.update(dt);
        let frame = self.frame();
        let (Some(window), Some(state)) = (self.window.clone(), self.egui_state.as_mut()) else {
            return;
        };
        let raw = state.take_egui_input(&window);
        let ctx = self.egui_ctx.clone();
        let output = ctx.run_ui(raw, |ui| self.ui(ui.ctx()));
        if let Some(state) = self.egui_state.as_mut() {
            state.handle_platform_output(&window, output.platform_output);
        }
        let jobs = ctx.tessellate(output.shapes, output.pixels_per_point);
        if let Some(r) = &mut self.renderer {
            r.scaler
                .update(dt, 1.0 / 60.0, self.settings.resolution_scaling);
            r.render(
                frame.as_ref(),
                &jobs,
                &output.textures_delta,
                output.pixels_per_point,
            );
        }
    }
}

impl ApplicationHandler<UserEvent> for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.window.is_some() {
            return;
        }
        #[allow(unused_mut)]
        let mut attributes = Window::default_attributes().with_title("WebSpades");
        #[cfg(target_arch = "wasm32")]
        {
            use wasm_bindgen::JsCast;
            use winit::platform::web::WindowAttributesExtWebSys;
            let canvas = web_sys::window()
                .and_then(|w| w.document())
                .and_then(|d| d.get_element_by_id("webspades"))
                .and_then(|e| e.dyn_into::<web_sys::HtmlCanvasElement>().ok());
            attributes = attributes.with_canvas(canvas).with_prevent_default(true);
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            attributes = attributes.with_inner_size(winit::dpi::LogicalSize::new(1280.0, 720.0));
        }
        let window = match event_loop.create_window(attributes) {
            Ok(w) => Arc::new(w),
            Err(e) => {
                fatal(&format!("Could not open a window: {e}"));
                event_loop.exit();
                return;
            }
        };
        self.egui_state = Some(egui_winit::State::new(
            self.egui_ctx.clone(),
            egui::ViewportId::ROOT,
            &window,
            Some(window.scale_factor() as f32),
            None,
            None,
        ));
        let size = window.inner_size();
        let proxy = self.proxy.clone();
        let w2 = window.clone();
        let make = async move {
            let result = Renderer::new(w2, size.width, size.height).await;
            let _ = proxy.send_event(UserEvent::Graphics(result));
        };
        #[cfg(not(target_arch = "wasm32"))]
        pollster::block_on(make);
        #[cfg(target_arch = "wasm32")]
        wasm_bindgen_futures::spawn_local(make);
        self.window = Some(window);
    }

    fn user_event(&mut self, event_loop: &ActiveEventLoop, event: UserEvent) {
        match event {
            UserEvent::Graphics(Ok(mut r)) => {
                r.set_vsync(self.settings.vsync);
                if let Some(w) = &self.window {
                    let size = w.inner_size();
                    r.resize(size.width, size.height);
                    w.request_redraw();
                }
                self.renderer = Some(r);
            }
            UserEvent::Graphics(Err(e)) => {
                fatal(&format!(
                    "WebSpades can't start: {e}. It needs WebGPU or WebGL2; try a current version of Chrome, Edge, Firefox or Safari."
                ));
                event_loop.exit();
            }
        }
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _id: WindowId, event: WindowEvent) {
        let Some(window) = self.window.clone() else {
            return;
        };
        // The UI gets events only while the mouse isn't captured for play.
        let ui_consumed = if !self.grabbed {
            self.egui_state
                .as_mut()
                .map(|s| s.on_window_event(&window, &event).consumed)
                .unwrap_or(false)
        } else {
            false
        };
        match event {
            WindowEvent::CloseRequested => event_loop.exit(),
            WindowEvent::Resized(size) => {
                if let Some(r) = &mut self.renderer {
                    r.resize(size.width, size.height);
                }
            }
            WindowEvent::Focused(false) => {
                self.held.clear();
            }
            WindowEvent::RedrawRequested => {
                self.redraw();
                window.request_redraw();
            }
            WindowEvent::KeyboardInput {
                event:
                    KeyEvent {
                        physical_key: PhysicalKey::Code(code),
                        state,
                        repeat,
                        ..
                    },
                ..
            } => {
                let name = format!("{code:?}");
                if name == "Escape" && state == ElementState::Pressed {
                    if self.ui.rebinding.take().is_some() {
                        return;
                    }
                    if self.grabbed {
                        self.release_mouse();
                        self.ui.menu_open = true;
                    } else if self.game.is_some() {
                        self.ui.menu_open = !self.ui.menu_open;
                    }
                    return;
                }
                if repeat || (ui_consumed && self.ui.rebinding.is_none()) {
                    return;
                }
                if self.grabbed || self.ui.rebinding.is_some() {
                    self.press(name, state == ElementState::Pressed);
                }
            }
            WindowEvent::MouseWheel { delta, .. } if self.grabbed => {
                let steps = match delta {
                    winit::event::MouseScrollDelta::LineDelta(_, y) => y,
                    winit::event::MouseScrollDelta::PixelDelta(p) => (p.y / 40.0) as f32,
                };
                if steps.abs() >= 0.5 {
                    let order = [Tool::Spade, Tool::Block, Tool::Gun];
                    let i = order.iter().position(|t| *t == self.tool).unwrap_or(2) as i32;
                    let next = (i - steps.signum() as i32).rem_euclid(3);
                    self.tool = order[next as usize];
                }
            }
            WindowEvent::MouseInput { state, button, .. } => {
                let name = match button {
                    MouseButton::Left => "MouseLeft",
                    MouseButton::Right => "MouseRight",
                    MouseButton::Middle => "MouseMiddle",
                    _ => return,
                }
                .to_owned();
                let pressed = state == ElementState::Pressed;
                if self.ui.rebinding.is_some() && pressed && !ui_consumed {
                    self.press(name, true);
                } else if self.grabbed {
                    self.press(name, pressed);
                } else if pressed
                    && self.playing()
                    && !self.ui.menu_open
                    && !self.ui.show_settings
                    && !self.ui.show_controls
                    && !self.hud.team_menu
                    && !self.hud.weapon_menu
                    && !self.egui_ctx.is_pointer_over_egui()
                {
                    // Grabbing must happen inside the click for browsers to allow it.
                    self.grab_mouse();
                }
            }
            _ => {}
        }
    }

    fn device_event(&mut self, _event_loop: &ActiveEventLoop, _id: DeviceId, event: DeviceEvent) {
        if let DeviceEvent::MouseMotion { delta } = event
            && self.grabbed
        {
            let k = self.settings.mouse_sensitivity * RADIANS_PER_PIXEL;
            let dy = if self.settings.invert_y {
                -delta.1
            } else {
                delta.1
            };
            self.yaw = (self.yaw - delta.0 as f32 * k).rem_euclid(std::f32::consts::TAU);
            self.pitch = (self.pitch - dy as f32 * k).clamp(-1.55, 1.55);
        }
    }

    fn about_to_wait(&mut self, _event_loop: &ActiveEventLoop) {
        if let Some(w) = &self.window {
            w.request_redraw();
        }
    }
}

/// Short build identifier (build time in base 36), shown on the start screen.
fn build_id() -> String {
    let mut n: u64 = env!("WEBSPADES_BUILD").parse().unwrap_or(0);
    let mut out = Vec::new();
    while n > 0 {
        out.push(b"0123456789abcdefghijklmnopqrstuvwxyz"[(n % 36) as usize]);
        n /= 36;
    }
    out.reverse();
    String::from_utf8(out).unwrap_or_default()
}

fn fatal(message: &str) {
    log::error!("{message}");
    #[cfg(target_arch = "wasm32")]
    crate::web::glue::show_fatal(message);
    #[cfg(not(target_arch = "wasm32"))]
    eprintln!("{message}");
}
