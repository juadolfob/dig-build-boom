//! Player settings, stored as TOML (a file on native, browser storage on the web), plus import
//! from a BetterSpades `config.ini`.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

/// Radians turned per pixel of mouse movement at sensitivity 1. Matches BetterSpades
/// (`sensitivity / 5 × 0.002`), so its values import unchanged.
pub const RADIANS_PER_PIXEL: f32 = 0.002 / 5.0;

/// Something a key or mouse button can be bound to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Action {
    Forward,
    Back,
    Left,
    Right,
    Jump,
    Crouch,
    Sprint,
    Sneak,
    /// Secondary use: aim with the gun, dig a column with the spade.
    Aim,
    /// Primary use: fire, swing, place.
    Use,
    Reload,
    Spade,
    Blocks,
    Gun,
    PickColour,
    FinePlace,
    PaletteLeft,
    PaletteRight,
    PaletteUp,
    PaletteDown,
    TeamMenu,
    WeaponMenu,
}

impl Action {
    pub const ALL: [Action; 22] = [
        Action::Forward,
        Action::Back,
        Action::Left,
        Action::Right,
        Action::Jump,
        Action::Crouch,
        Action::Sprint,
        Action::Sneak,
        Action::Use,
        Action::Aim,
        Action::Reload,
        Action::Spade,
        Action::Blocks,
        Action::Gun,
        Action::PickColour,
        Action::FinePlace,
        Action::PaletteLeft,
        Action::PaletteRight,
        Action::PaletteUp,
        Action::PaletteDown,
        Action::TeamMenu,
        Action::WeaponMenu,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Action::Forward => "Forward",
            Action::Back => "Back",
            Action::Left => "Left",
            Action::Right => "Right",
            Action::Jump => "Jump",
            Action::Crouch => "Crouch",
            Action::Sprint => "Sprint",
            Action::Sneak => "Sneak",
            Action::Use => "Fire / swing / place",
            Action::Aim => "Aim / dig column",
            Action::Reload => "Reload",
            Action::Spade => "Spade",
            Action::Blocks => "Blocks",
            Action::Gun => "Gun",
            Action::PickColour => "Pick block colour",
            Action::FinePlace => "Place small block",
            Action::PaletteLeft => "Palette left",
            Action::PaletteRight => "Palette right",
            Action::PaletteUp => "Palette up",
            Action::PaletteDown => "Palette down",
            Action::TeamMenu => "Choose team",
            Action::WeaponMenu => "Choose weapon",
        }
    }
}

/// Crouch's default depends on whether browser shortcuts are locked (see `client/input` spec).
pub fn default_binding(action: Action, shortcuts_locked: bool) -> &'static str {
    match action {
        Action::Forward => "KeyW",
        Action::Back => "KeyS",
        Action::Left => "KeyA",
        Action::Right => "KeyD",
        Action::Jump => "Space",
        Action::Crouch if shortcuts_locked => "ControlLeft",
        Action::Crouch => "KeyC",
        Action::Sprint => "ShiftLeft",
        Action::Sneak => "KeyV",
        Action::Aim => "MouseRight",
        Action::Use => "MouseLeft",
        Action::Reload => "KeyR",
        Action::Spade => "Digit1",
        Action::Blocks => "Digit2",
        Action::Gun => "Digit3",
        Action::PickColour => "KeyE",
        Action::FinePlace => "AltLeft",
        Action::PaletteLeft => "ArrowLeft",
        Action::PaletteRight => "ArrowRight",
        Action::PaletteUp => "ArrowUp",
        Action::PaletteDown => "ArrowDown",
        Action::TeamMenu => "Comma",
        Action::WeaponMenu => "Period",
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub name: String,
    pub server: String,
    pub mouse_sensitivity: f32,
    pub invert_y: bool,
    /// Vertical field of view in degrees.
    pub fov: f32,
    /// 0.0–1.0.
    pub volume: f32,
    pub vsync: bool,
    pub resolution_scaling: bool,
    /// Only actions the player rebound; the rest use [`default_binding`].
    pub bindings: BTreeMap<Action, String>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            name: String::new(),
            server: String::new(),
            mouse_sensitivity: 5.0,
            invert_y: false,
            fov: 70.0,
            volume: 0.7,
            vsync: true,
            resolution_scaling: true,
            bindings: BTreeMap::new(),
        }
    }
}

impl Settings {
    pub fn to_toml(&self) -> String {
        toml::to_string_pretty(self).expect("settings always serialise")
    }

    /// Unknown or broken settings fall back to defaults field by field.
    pub fn from_toml(text: &str) -> Self {
        toml::from_str(text).unwrap_or_default()
    }

    pub fn binding(&self, action: Action, shortcuts_locked: bool) -> String {
        self.bindings
            .get(&action)
            .cloned()
            .unwrap_or_else(|| default_binding(action, shortcuts_locked).to_owned())
    }

    pub fn rebind(&mut self, action: Action, input: &str) {
        self.bindings.insert(action, input.to_owned());
    }

    /// Inputs bound to more than one action.
    pub fn conflicts(&self, shortcuts_locked: bool) -> Vec<(String, Vec<Action>)> {
        let mut by_input: BTreeMap<String, Vec<Action>> = BTreeMap::new();
        for a in Action::ALL {
            by_input
                .entry(self.binding(a, shortcuts_locked))
                .or_default()
                .push(a);
        }
        by_input.into_iter().filter(|(_, a)| a.len() > 1).collect()
    }

    /// Whether crouch is bound to Ctrl, which can close a browser tab without the keyboard lock.
    pub fn crouch_on_ctrl(&self, shortcuts_locked: bool) -> bool {
        self.binding(Action::Crouch, shortcuts_locked)
            .starts_with("Control")
    }

    /// Import the settings WebSpades understands from a BetterSpades `config.ini`. Returns how many
    /// values were imported.
    pub fn import_betterspades(&mut self, ini: &str) -> usize {
        let mut section = String::new();
        let mut imported = 0;
        for line in ini.lines() {
            let line = line.trim();
            if line.starts_with('[') && line.ends_with(']') {
                section = line[1..line.len() - 1].trim().to_owned();
                continue;
            }
            let Some((key, value)) = line.split_once('=') else {
                continue;
            };
            let (key, value) = (key.trim(), value.trim());
            match (section.as_str(), key) {
                ("client", "mouse_sensitivity") => {
                    if let Ok(v) = value.parse() {
                        self.mouse_sensitivity = v;
                        imported += 1;
                    }
                }
                ("client", "camera_fov") => {
                    if let Ok(v) = value.parse::<f32>() {
                        self.fov = v.clamp(60.0, 110.0);
                        imported += 1;
                    }
                }
                ("client", "vol") => {
                    if let Ok(v) = value.parse::<f32>() {
                        self.volume = (v / 10.0).clamp(0.0, 1.0);
                        imported += 1;
                    }
                }
                ("client", "inverty") => {
                    self.invert_y = value != "0";
                    imported += 1;
                }
                ("client", "name") if !value.is_empty() => {
                    self.name = value.to_owned();
                    imported += 1;
                }
                ("controls", name) => {
                    let action = match name {
                        "move_forward" => Action::Forward,
                        "move_backward" => Action::Back,
                        "move_left" => Action::Left,
                        "move_right" => Action::Right,
                        "jump" => Action::Jump,
                        "crouch" => Action::Crouch,
                        "sprint" => Action::Sprint,
                        "sneak" => Action::Sneak,
                        _ => continue,
                    };
                    let code = value
                        .strip_prefix("0x")
                        .map(|h| i64::from_str_radix(h, 16))
                        .unwrap_or_else(|| value.parse());
                    if let Some(key) = code.ok().and_then(glfw_key_name) {
                        self.rebind(action, &key);
                        imported += 1;
                    }
                }
                _ => {}
            }
        }
        imported
    }
}

/// GLFW key code (as BetterSpades stores it) → our key name.
fn glfw_key_name(code: i64) -> Option<String> {
    Some(match code {
        32 => "Space".into(),
        48..=57 => format!("Digit{}", code - 48),
        65..=90 => format!("Key{}", (code as u8) as char),
        256 => "Escape".into(),
        257 => "Enter".into(),
        258 => "Tab".into(),
        262 => "ArrowRight".into(),
        263 => "ArrowLeft".into(),
        264 => "ArrowDown".into(),
        265 => "ArrowUp".into(),
        290..=301 => format!("F{}", code - 289),
        340 => "ShiftLeft".into(),
        341 => "ControlLeft".into(),
        342 => "AltLeft".into(),
        344 => "ShiftRight".into(),
        345 => "ControlRight".into(),
        346 => "AltRight".into(),
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crouch_default_depends_on_keyboard_lock() {
        let s = Settings::default();
        assert_eq!(s.binding(Action::Crouch, false), "KeyC");
        assert_eq!(s.binding(Action::Crouch, true), "ControlLeft");
    }

    #[test]
    fn rebind_crouch() {
        let mut s = Settings::default();
        s.rebind(Action::Crouch, "KeyQ");
        assert_eq!(s.binding(Action::Crouch, true), "KeyQ");
        assert_eq!(s.binding(Action::Crouch, false), "KeyQ");
    }

    #[test]
    fn conflicts_are_reported() {
        let mut s = Settings::default();
        assert!(s.conflicts(false).is_empty());
        s.rebind(Action::Jump, "KeyW");
        assert_eq!(
            s.conflicts(false),
            vec![("KeyW".to_string(), vec![Action::Forward, Action::Jump])]
        );
    }

    #[test]
    fn toml_round_trip_and_bad_input() {
        let mut s = Settings {
            mouse_sensitivity: 2.5,
            ..Settings::default()
        };
        s.rebind(Action::Sneak, "KeyX");
        assert_eq!(Settings::from_toml(&s.to_toml()), s);
        assert_eq!(Settings::from_toml("not = [toml"), Settings::default());
        let partial = Settings::from_toml("fov = 90.0");
        assert_eq!(partial.fov, 90.0);
        assert_eq!(partial.mouse_sensitivity, 5.0);
    }

    #[test]
    fn import_betterspades_config() {
        let ini = "\r\n[client]\r\nname           = Deuce\r\nmouse_sensitivity = 0.5\r\n\
                   camera_fov = 90.0\r\nvol = 4\r\n\r\n[controls]\r\ncrouch = 67\r\njump = 32\r\n\
                   reload = 82\r\n";
        let mut s = Settings::default();
        assert_eq!(s.import_betterspades(ini), 6);
        assert_eq!(s.mouse_sensitivity, 0.5);
        assert_eq!(s.fov, 90.0);
        assert_eq!(s.volume, 0.4);
        assert_eq!(s.name, "Deuce");
        assert_eq!(s.binding(Action::Crouch, true), "KeyC");
        // Same turn per mouse movement as BetterSpades: 0.5 / 5 × 0.002 rad per pixel.
        assert_eq!(s.mouse_sensitivity * RADIANS_PER_PIXEL, 0.5 / 5.0 * 0.002);
    }
}
