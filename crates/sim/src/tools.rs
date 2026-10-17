//! Tools and guns: AoS 0.75 values, timings in ticks, and the per-tick state machine that both
//! client (prediction) and server (authority) run on the same inputs.

use serde::{Deserialize, Serialize};

use crate::ray::Zone;

/// The tool a player holds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
pub enum Tool {
    Spade,
    Block,
    #[default]
    Gun,
}

impl Tool {
    pub const fn to_u8(self) -> u8 {
        match self {
            Tool::Spade => 0,
            Tool::Block => 1,
            Tool::Gun => 2,
        }
    }

    pub const fn from_u8(v: u8) -> Self {
        match v {
            0 => Tool::Spade,
            1 => Tool::Block,
            _ => Tool::Gun,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
pub enum Weapon {
    #[default]
    Rifle,
    Smg,
    Shotgun,
}

impl Weapon {
    pub const ALL: [Weapon; 3] = [Weapon::Rifle, Weapon::Smg, Weapon::Shotgun];

    pub const fn to_u8(self) -> u8 {
        match self {
            Weapon::Rifle => 0,
            Weapon::Smg => 1,
            Weapon::Shotgun => 2,
        }
    }

    pub const fn from_u8(v: u8) -> Self {
        match v {
            1 => Weapon::Smg,
            2 => Weapon::Shotgun,
            _ => Weapon::Rifle,
        }
    }

    pub const fn name(self) -> &'static str {
        match self {
            Weapon::Rifle => "Rifle",
            Weapon::Smg => "SMG",
            Weapon::Shotgun => "Shotgun",
        }
    }

    pub const fn spec(self) -> WeaponSpec {
        match self {
            Weapon::Rifle => WeaponSpec {
                interval: 30,
                magazine: 10,
                reserve: 50,
                reload: 150,
                shell_by_shell: false,
                pellets: 1,
                spread: 0.006,
                damage: [100, 49, 33, 33],
                block_damage: 50,
                recoil_pitch: 0.05,
                recoil_yaw: 0.0001,
                crouch_steadies: true,
            },
            Weapon::Smg => WeaponSpec {
                interval: 6,
                magazine: 30,
                reserve: 120,
                reload: 150,
                shell_by_shell: false,
                pellets: 1,
                spread: 0.012,
                damage: [75, 29, 18, 18],
                block_damage: 34,
                recoil_pitch: 0.0125,
                recoil_yaw: 0.00005,
                crouch_steadies: true,
            },
            Weapon::Shotgun => WeaponSpec {
                interval: 60,
                magazine: 6,
                reserve: 48,
                reload: 30,
                shell_by_shell: true,
                pellets: 8,
                spread: 0.024,
                damage: [37, 27, 16, 16],
                block_damage: 20,
                recoil_pitch: 0.1,
                recoil_yaw: 0.0002,
                crouch_steadies: false,
            },
        }
    }
}

/// Behaviour of one gun. Times are in ticks (1/60 s).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WeaponSpec {
    pub interval: u32,
    pub magazine: u16,
    pub reserve: u16,
    /// Whole-magazine reload time, or time per shell when `shell_by_shell`.
    pub reload: u32,
    pub shell_by_shell: bool,
    pub pellets: u8,
    pub spread: f32,
    /// Head, torso, arms, legs.
    pub damage: [u8; 4],
    pub block_damage: u8,
    pub recoil_pitch: f32,
    pub recoil_yaw: f32,
    /// Crouching halves the spread.
    pub crouch_steadies: bool,
}

impl WeaponSpec {
    pub fn damage_for(&self, zone: Zone) -> u8 {
        self.damage[zone.index()]
    }
}

/// Timings in ticks and other tool constants.
pub mod rules {
    pub const SWITCH: u32 = 30;
    pub const SPADE_SWING: u32 = 12;
    pub const DIG_COLUMN: u32 = 60;
    pub const PLACE: u32 = 30;
    pub const RESPAWN: u32 = 300;
    pub const PROTECTION: u32 = 120;
    pub const BLOCK_HEAL: u32 = 600;
    /// Block stock in 0.5 m block units.
    pub const BLOCK_STOCK: u16 = 100;
    pub const SPADE_BLOCK_DAMAGE: u8 = 50;
    pub const SPADE_PLAYER_DAMAGE: u8 = 80;
    pub const BLOCK_HEALTH: u8 = 100;
    /// Reach in meters.
    pub const SPADE_REACH: f32 = 4.0;
    pub const BUILD_REACH: f32 = 5.0;
    pub const BULLET_RANGE: f32 = 128.0;
    pub const MAX_HEALTH: u8 = 100;
}

/// Tool-related input for one tick.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ToolInput {
    pub tool: Tool,
    pub primary: bool,
    pub secondary: bool,
    pub reload: bool,
    /// Fine placement modifier (Shift or Alt) is held.
    pub fine: bool,
    pub crouch: bool,
}

/// Something a tick of tool use produced; the server resolves its effect.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ToolAction {
    Fire,
    Swing,
    DigColumn,
    Place { fine: bool },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
enum Reload {
    /// Whole magazine finishes at this tick.
    Full(u64),
    /// Next shell goes in at this tick.
    Shell(u64),
}

/// A player's tools and their timers. Time is a tick counter supplied by the caller (the input
/// sequence number), so client prediction and server agree exactly.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ToolState {
    pub tool: Tool,
    pub weapon: Weapon,
    pub magazine: u16,
    pub reserve: u16,
    pub blocks: u16,
    pub colour: u32,
    ready_at: u64,
    next_shot: u64,
    next_swing: u64,
    next_dig: u64,
    next_place: u64,
    reload: Option<Reload>,
    last_tick: Option<u64>,
}

impl ToolState {
    pub fn new(weapon: Weapon, colour: u32) -> Self {
        let spec = weapon.spec();
        Self {
            tool: Tool::Gun,
            weapon,
            magazine: spec.magazine,
            reserve: spec.reserve,
            blocks: rules::BLOCK_STOCK,
            colour,
            ready_at: 0,
            next_shot: 0,
            next_swing: 0,
            next_dig: 0,
            next_place: 0,
            reload: None,
            last_tick: None,
        }
    }

    pub fn spec(&self) -> WeaponSpec {
        self.weapon.spec()
    }

    pub fn reloading(&self) -> bool {
        self.reload.is_some()
    }

    /// Whether the held tool is still being raised at tick `now`.
    pub fn switching(&self, now: u64) -> bool {
        now < self.ready_at
    }

    /// Add block units (from digging), up to the stock limit.
    pub fn refund_blocks(&mut self, n: u16) {
        self.blocks = (self.blocks + n).min(rules::BLOCK_STOCK);
    }

    /// Advance to tick `now` with this input. Returns what the player did.
    pub fn tick(&mut self, now: u64, input: ToolInput) -> Option<ToolAction> {
        if self.last_tick.is_none() {
            self.ready_at = now;
        }
        self.last_tick = Some(now);
        let spec = self.spec();

        if input.tool != self.tool {
            self.tool = input.tool;
            self.ready_at = now + rules::SWITCH as u64;
            self.reload = None;
        }

        // Reload progress.
        match self.reload {
            Some(Reload::Full(done)) if now >= done => {
                let moved = (spec.magazine - self.magazine).min(self.reserve);
                self.magazine += moved;
                self.reserve -= moved;
                self.reload = None;
            }
            Some(Reload::Shell(at)) if now >= at => {
                self.magazine += 1;
                self.reserve -= 1;
                self.reload = (self.magazine < spec.magazine && self.reserve > 0)
                    .then_some(Reload::Shell(now + spec.reload as u64));
            }
            _ => {}
        }

        let ready = now >= self.ready_at;
        match self.tool {
            Tool::Gun => {
                let wants_reload =
                    input.reload || (input.primary && self.magazine == 0 && self.reload.is_none());
                if wants_reload
                    && self.reload.is_none()
                    && self.magazine < spec.magazine
                    && self.reserve > 0
                    && !(input.primary && self.magazine > 0)
                {
                    let delay = spec.reload as u64;
                    self.reload = Some(if spec.shell_by_shell {
                        Reload::Shell(now + delay)
                    } else {
                        Reload::Full(now + delay)
                    });
                }
                let interruptible = matches!(self.reload, Some(Reload::Shell(_)));
                if input.primary
                    && ready
                    && now >= self.next_shot
                    && self.magazine > 0
                    && (self.reload.is_none() || interruptible)
                {
                    self.reload = None;
                    self.magazine -= 1;
                    self.next_shot = now + spec.interval as u64;
                    return Some(ToolAction::Fire);
                }
                None
            }
            Tool::Spade => {
                if input.primary && ready && now >= self.next_swing {
                    self.next_swing = now + rules::SPADE_SWING as u64;
                    return Some(ToolAction::Swing);
                }
                if input.secondary && ready && now >= self.next_dig {
                    self.next_dig = now + rules::DIG_COLUMN as u64;
                    return Some(ToolAction::DigColumn);
                }
                None
            }
            Tool::Block => {
                if input.primary && ready && now >= self.next_place {
                    self.next_place = now + rules::PLACE as u64;
                    return Some(ToolAction::Place { fine: input.fine });
                }
                None
            }
        }
    }
}

/// Deterministic pseudo-random value in −1..1 for (player, sequence, pellet, axis).
fn noise(player: u8, seq: u32, pellet: u8, axis: u8) -> f32 {
    let mut h = (player as u32).wrapping_mul(0x9E37_79B1)
        ^ seq.wrapping_mul(0x85EB_CA77)
        ^ ((pellet as u32) << 8 | axis as u32).wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 15;
    (h >> 8) as f32 / (1u32 << 23) as f32 - 1.0
}

/// Direction of one pellet: the view direction plus spread, normalised. The same inputs always
/// give the same direction, on client and server alike.
pub fn pellet_direction(
    view: [f32; 3],
    spec: &WeaponSpec,
    aiming: bool,
    crouched: bool,
    player: u8,
    seq: u32,
    pellet: u8,
) -> [f32; 3] {
    let mut spread = spec.spread;
    if aiming {
        spread *= 0.5;
    }
    if crouched && spec.crouch_steadies {
        spread *= 0.5;
    }
    let d: [f32; 3] =
        std::array::from_fn(|a| view[a] + noise(player, seq, pellet, a as u8) * spread);
    let len = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt();
    d.map(|v| v / len)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    fn fire() -> ToolInput {
        ToolInput {
            tool: Tool::Gun,
            primary: true,
            ..Default::default()
        }
    }

    fn run(
        state: &mut ToolState,
        from: u64,
        ticks: u64,
        input: ToolInput,
    ) -> Vec<(u64, ToolAction)> {
        (from..from + ticks)
            .filter_map(|t| state.tick(t, input).map(|a| (t, a)))
            .collect()
    }

    #[test]
    fn smg_fires_10_shots_per_second() {
        let mut s = ToolState::new(Weapon::Smg, 0);
        assert_eq!(run(&mut s, 0, 60, fire()).len(), 10);
        assert_eq!(s.magazine, 20);
    }

    #[test]
    fn rifle_fires_twice_per_second() {
        let mut s = ToolState::new(Weapon::Rifle, 0);
        assert_eq!(run(&mut s, 0, 60, fire()).len(), 2);
    }

    #[test]
    fn switching_delays_use() {
        let mut s = ToolState::new(Weapon::Rifle, 0);
        s.tick(
            0,
            ToolInput {
                tool: Tool::Spade,
                ..Default::default()
            },
        );
        s.tick(1, ToolInput::default()); // back to the gun at tick 1
        let shots = run(&mut s, 2, 60, fire());
        assert_eq!(
            shots.first().map(|s| s.0),
            Some(31),
            "first shot 0.5 s after the switch"
        );
    }

    #[test]
    fn empty_magazine_does_not_fire_and_reloads() {
        let mut s = ToolState::new(Weapon::Rifle, 0);
        s.magazine = 0;
        assert!(run(&mut s, 0, 10, fire()).is_empty());
        assert!(s.reloading());
    }

    #[test]
    fn rifle_reload() {
        let mut s = ToolState::new(Weapon::Rifle, 0);
        s.magazine = 3;
        let reload = ToolInput {
            tool: Tool::Gun,
            reload: true,
            ..Default::default()
        };
        s.tick(0, reload);
        run(&mut s, 1, 149, ToolInput::default());
        assert_eq!(s.magazine, 3, "not before 2.5 s");
        s.tick(150, ToolInput::default());
        assert_eq!((s.magazine, s.reserve), (10, 43));
    }

    #[test]
    fn shotgun_reload_interrupted_by_firing() {
        let mut s = ToolState::new(Weapon::Shotgun, 0);
        s.magazine = 2;
        let reload = ToolInput {
            tool: Tool::Gun,
            reload: true,
            ..Default::default()
        };
        s.tick(0, reload);
        run(&mut s, 1, 71, ToolInput::default()); // up to tick 71 (1.18 s)
        assert_eq!(s.magazine, 4, "two shells in after 1.0 s");
        assert_eq!(s.tick(72, fire()), Some(ToolAction::Fire));
        assert_eq!(s.magazine, 3);
        assert!(!s.reloading());
    }

    #[test]
    fn cannot_reload_full_or_without_reserve() {
        let mut s = ToolState::new(Weapon::Smg, 0);
        let reload = ToolInput {
            tool: Tool::Gun,
            reload: true,
            ..Default::default()
        };
        s.tick(0, reload);
        assert!(!s.reloading(), "magazine is full");
        s.magazine = 5;
        s.reserve = 0;
        s.tick(1, reload);
        assert!(!s.reloading(), "reserve is empty");
    }

    #[test]
    fn spade_swings_five_times_per_second() {
        let mut s = ToolState::new(Weapon::Rifle, 0);
        let spade = ToolInput {
            tool: Tool::Spade,
            primary: true,
            ..Default::default()
        };
        s.tick(0, spade);
        let swings = run(&mut s, 30, 60, spade);
        assert_eq!(swings.len(), 5);
    }

    #[test]
    fn placing_every_half_second() {
        let mut s = ToolState::new(Weapon::Rifle, 0);
        let place = ToolInput {
            tool: Tool::Block,
            primary: true,
            fine: true,
            ..Default::default()
        };
        s.tick(0, place);
        let placed = run(&mut s, 30, 60, place);
        assert_eq!(placed.len(), 2);
        assert_eq!(placed[0].1, ToolAction::Place { fine: true });
    }

    #[test]
    fn spread_is_deterministic_and_halved_when_aiming() {
        let spec = Weapon::Rifle.spec();
        let view = [1.0, 0.0, 0.0];
        let a = pellet_direction(view, &spec, false, false, 3, 77, 0);
        assert_eq!(a, pellet_direction(view, &spec, false, false, 3, 77, 0));
        let max_dev = |aim: bool| {
            (0..100)
                .map(|seq| {
                    let d = pellet_direction(view, &spec, aim, false, 1, seq, 0);
                    d[1].abs().max(d[2].abs())
                })
                .fold(0.0f32, f32::max)
        };
        let (unaimed, aimed) = (max_dev(false), max_dev(true));
        assert!(aimed <= unaimed * 0.5 + 1e-6, "{aimed} vs {unaimed}");
    }

    #[test]
    fn shotgun_spreads_widest() {
        let view = [1.0, 0.0, 0.0];
        let dev = |w: Weapon| {
            let spec = w.spec();
            (0..100)
                .map(|seq| {
                    let d = pellet_direction(view, &spec, false, false, 1, seq, 0);
                    d[1].abs().max(d[2].abs())
                })
                .fold(0.0f32, f32::max)
        };
        assert!(dev(Weapon::Shotgun) > dev(Weapon::Smg));
        assert!(dev(Weapon::Smg) > dev(Weapon::Rifle));
    }

    #[test]
    fn damage_table() {
        let rifle = Weapon::Rifle.spec();
        assert_eq!(rifle.damage_for(Zone::Head), 100);
        assert_eq!(100 - 2 * rifle.damage_for(Zone::Torso) as i32, 2);
    }
}
