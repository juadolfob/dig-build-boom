//! Server tests for teams, health, respawn, weapons, spade, building, block damage and lag
//! compensation. Included from `game.rs`, so `super` is the game module.

use super::*;
use std::collections::HashMap;
use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};
use webspades_sim::block::{Block, Cell};
use webspades_sim::tools::{Tool, ToolInput};
use webspades_sim::{World, WorldSize};

/// Flat ground: blocks z 2..=7 solid, so the surface is at 4.0 m.
const GROUND: f32 = 4.0;

fn arena() -> Game {
    let mut world = World::new(WorldSize::new(256, 256, 64)).unwrap();
    for x in 0..256 {
        for y in 0..256 {
            for z in 2..8 {
                world.set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
            }
        }
    }
    world.compact();
    Game::new(
        MapFile::from_world(&world, MapMetadata::default()),
        GameConfig::default(),
    )
    .unwrap()
}

struct T {
    game: Game,
    rx: HashMap<PlayerId, UnboundedReceiver<Outgoing>>,
    conn: HashMap<PlayerId, ConnId>,
    seq: HashMap<PlayerId, u32>,
}

impl T {
    fn new() -> Self {
        Self {
            game: arena(),
            rx: HashMap::new(),
            conn: HashMap::new(),
            seq: HashMap::new(),
        }
    }

    /// Join a player and wait until they spawn. Returns their id.
    fn join(&mut self, name: &str) -> PlayerId {
        let cid = 100 + self.conn.len() as ConnId;
        let (tx, rx) = unbounded_channel();
        self.game.connect(cid, tx);
        self.send_raw(
            cid,
            ClientMsg::Hello {
                protocol: PROTOCOL_VERSION,
                name: name.into(),
            },
        );
        self.send_raw(cid, ClientMsg::MapStatus { cached: None });
        let pid = self.game.conns[&cid].player.expect("joined");
        for _ in 0..400 {
            self.game.tick();
            if self.game.players[&pid].alive() {
                break;
            }
        }
        self.conn.insert(pid, cid);
        self.rx.insert(pid, rx);
        self.seq.insert(pid, 0);
        pid
    }

    fn send_raw(&mut self, cid: ConnId, msg: ClientMsg) {
        self.game.receive(cid, Frame::Binary(proto::encode(&msg)));
    }

    fn send(&mut self, pid: PlayerId, msg: ClientMsg) {
        let cid = self.conn[&pid];
        self.send_raw(cid, msg);
    }

    fn messages(&mut self, pid: PlayerId) -> Vec<ServerMsg> {
        let rx = self.rx.get_mut(&pid).unwrap();
        let mut out = Vec::new();
        while let Ok(o) = rx.try_recv() {
            if let Outgoing::Frame(f) = o {
                out.push(proto::decode(&f).unwrap());
            }
        }
        out
    }

    fn clear(&mut self) {
        let ids: Vec<PlayerId> = self.rx.keys().copied().collect();
        for id in ids {
            self.messages(id);
        }
    }

    /// Move a player, end their spawn protection and reset their history.
    fn put(&mut self, pid: PlayerId, x: f32, y: f32) {
        let tick = self.game.tick;
        let p = self.game.players.get_mut(&pid).unwrap();
        p.body = PlayerBody::new([x, y, GROUND + 0.001]);
        p.body.grounded = true;
        p.history.clear();
        p.history.push_back(Past {
            tick,
            pos: p.body.pos,
            crouched: false,
            yaw: 0.0,
        });
        if let Life::Alive {
            protected_until, ..
        } = &mut p.life
        {
            *protected_until = 0;
        }
    }

    fn health(&self, pid: PlayerId) -> u8 {
        self.game.players[&pid].health()
    }

    /// Send one input for `pid` aiming at `target` (m) and run one tick for everyone.
    /// `view_back` is how many ticks behind the client's view of others was.
    fn input_at(&mut self, pid: PlayerId, target: [f32; 3], tools: ToolInput, view_back: u32) {
        let eye = self.game.players[&pid].body.eye(&self.game.params);
        let d = [target[0] - eye[0], target[1] - eye[1], target[2] - eye[2]];
        let yaw = d[1].atan2(d[0]);
        let pitch = d[2].atan2((d[0] * d[0] + d[1] * d[1]).sqrt());
        let frame = InputFrame::new(
            MoveInput {
                yaw,
                pitch,
                crouch: tools.crouch,
                ..Default::default()
            },
            tools,
        );
        let seq = self.seq[&pid];
        self.seq.insert(pid, seq + 1);
        // The input is simulated during the next tick.
        let view_tick = (self.game.tick + 1).saturating_sub(view_back);
        self.send(
            pid,
            ClientMsg::Input {
                first_seq: seq,
                view_tick,
                frames: vec![frame],
            },
        );
        self.game.tick();
    }

    fn fire(&mut self, pid: PlayerId, target: [f32; 3]) {
        self.input_at(pid, target, gun(), 0);
    }

    /// Hold `tool` (without using it) long enough for the switch delay to pass.
    fn equip(&mut self, pid: PlayerId, tool: Tool, aim: [f32; 3]) {
        for _ in 0..31 {
            self.input_at(
                pid,
                aim,
                ToolInput {
                    tool,
                    ..Default::default()
                },
                0,
            );
        }
    }

    /// Idle ticks: nobody sends input, but connections stay alive.
    fn wait(&mut self, ticks: u32) {
        for i in 0..ticks {
            if i % 60 == 0 {
                let ids: Vec<PlayerId> = self.conn.keys().copied().collect();
                for id in ids {
                    self.send(id, ClientMsg::KeepAlive);
                }
            }
            self.game.tick();
        }
    }
}

fn gun() -> ToolInput {
    ToolInput {
        tool: Tool::Gun,
        primary: true,
        ..Default::default()
    }
}

fn head_of(x: f32, y: f32) -> [f32; 3] {
    [x, y, GROUND + 2.3]
}

fn torso_of(x: f32, y: f32) -> [f32; 3] {
    [x, y, GROUND + 1.5]
}

/// Two players on opposite teams, 10 m apart, protection ended.
fn duel() -> (T, PlayerId, PlayerId) {
    let mut t = T::new();
    let a = t.join("Alpha");
    let b = t.join("Bravo");
    assert_ne!(t.game.players[&a].team, t.game.players[&b].team);
    t.wait(60);
    t.put(a, 40.0, 64.0);
    t.put(b, 50.0, 64.0);
    t.clear();
    (t, a, b)
}

#[test]
fn teams_are_balanced() {
    let mut t = T::new();
    let teams: Vec<u8> = ["a", "b", "c"]
        .iter()
        .map(|n| {
            let id = t.join(n);
            t.game.players[&id].team
        })
        .collect();
    assert_eq!(teams, vec![0, 1, 0]);
}

#[test]
fn fallback_spawn_points_are_on_the_quarter_lines() {
    let t = T::new();
    assert_eq!(
        t.game.spawn_point(1)[0],
        96.0,
        "east quarter of a 128 m map"
    );
    assert_eq!(t.game.spawn_point(0)[0], 32.0);
    assert_eq!(t.game.spawn_point(0)[1], 64.0);
}

#[test]
fn rifle_headshot_kills_and_is_announced() {
    let (mut t, a, b) = duel();
    t.fire(a, head_of(50.0, 64.0));
    assert!(!t.game.players[&b].alive());
    assert!(t.messages(a).contains(&ServerMsg::Killed {
        killer: Some(a),
        victim: b,
        cause: KillCause::Headshot(Weapon::Rifle.to_u8()),
    }));
}

#[test]
fn two_rifle_body_shots_leave_2_health() {
    let (mut t, a, b) = duel();
    t.fire(a, torso_of(50.0, 64.0));
    for _ in 0..29 {
        t.input_at(a, torso_of(50.0, 64.0), ToolInput::default(), 0);
    }
    t.fire(a, torso_of(50.0, 64.0));
    assert_eq!(t.health(b), 2);
}

#[test]
fn no_friendly_fire() {
    let mut t = T::new();
    let a = t.join("Alpha");
    let _b = t.join("Bravo");
    let c = t.join("Charlie");
    assert_eq!(t.game.players[&a].team, t.game.players[&c].team);
    t.put(a, 40.0, 64.0);
    t.put(c, 50.0, 64.0);
    t.fire(a, head_of(50.0, 64.0));
    assert_eq!(t.health(c), 100);
}

#[test]
fn spawn_protection_until_firing() {
    let (mut t, a, b) = duel();
    let tick = t.game.tick;
    if let Life::Alive {
        protected_until, ..
    } = &mut t.game.players.get_mut(&b).unwrap().life
    {
        *protected_until = tick + rules::PROTECTION;
    }
    t.fire(a, torso_of(50.0, 64.0));
    assert_eq!(t.health(b), 100, "protected");
    // b shoots back, which ends the protection.
    t.fire(b, torso_of(40.0, 64.0));
    for _ in 0..29 {
        t.input_at(a, torso_of(50.0, 64.0), ToolInput::default(), 0);
    }
    t.fire(a, torso_of(50.0, 64.0));
    assert_eq!(t.health(b), 51);
}

#[test]
fn respawn_after_5_s_with_chosen_weapon() {
    let (mut t, a, b) = duel();
    t.send(
        b,
        ClientMsg::ChooseWeapon {
            weapon: Weapon::Shotgun.to_u8(),
        },
    );
    t.fire(a, head_of(50.0, 64.0));
    let died = t.game.tick;
    while !t.game.players[&b].alive() {
        t.game.tick();
        assert!(t.game.tick - died <= rules::RESPAWN + 1);
    }
    assert_eq!(t.game.tick - died, rules::RESPAWN);
    let tools = t.game.players[&b].tools;
    assert_eq!(tools.weapon, Weapon::Shotgun);
    assert_eq!((tools.magazine, tools.reserve, tools.blocks), (6, 48, 100));
    assert_eq!(t.health(b), 100);
}

#[test]
fn dead_players_cannot_act() {
    let (mut t, a, b) = duel();
    t.fire(a, head_of(50.0, 64.0));
    t.input_at(b, head_of(40.0, 64.0), gun(), 0);
    assert_eq!(t.health(a), 100);
}

#[test]
fn switching_team_while_alive_dies_and_respawns_on_new_team() {
    let (mut t, a, _) = duel();
    t.send(a, ClientMsg::ChooseTeam { team: 1 });
    assert!(!t.game.players[&a].alive());
    assert!(t.messages(a).contains(&ServerMsg::Killed {
        killer: None,
        victim: a,
        cause: KillCause::TeamChange,
    }));
    t.wait(rules::RESPAWN);
    assert!(t.game.players[&a].alive());
    assert_eq!(t.game.players[&a].team, 1);
}

#[test]
fn fall_damage_is_applied() {
    let (mut t, a, _) = duel();
    t.game.players.get_mut(&a).unwrap().body = PlayerBody::new([40.0, 64.0, GROUND + 15.0]);
    for _ in 0..200 {
        t.input_at(a, [41.0, 64.0, GROUND + 15.0], ToolInput::default(), 0);
    }
    let h = t.health(a);
    assert!((55..=65).contains(&h), "health {h}");
}

#[test]
fn wall_stops_bullets_and_takes_block_damage() {
    let (mut t, a, b) = duel();
    for y in 120..140 {
        for z in 8..16 {
            t.game
                .world
                .set_cell_raw(BlockPos::new(90, y, z), Cell::DIRT); // x = 45 m
        }
    }
    t.fire(a, head_of(50.0, 64.0));
    assert_eq!(t.health(b), 100);
    assert_eq!(t.game.block_damage.values().next().map(|d| d.0), Some(50));
}

#[test]
fn nearer_enemy_shields_the_farther_one() {
    let mut t = T::new();
    let a = t.join("A");
    let b = t.join("B");
    let _c = t.join("C");
    let d = t.join("D");
    t.put(a, 40.0, 64.0);
    t.put(b, 50.0, 64.0);
    t.put(d, 55.0, 64.0);
    t.fire(a, torso_of(55.0, 64.0));
    assert_eq!((t.health(b), t.health(d)), (51, 100));
}

#[test]
fn smg_breaks_block_in_three_shots_and_damage_fades() {
    let (mut t, a, _) = duel();
    t.game.players.get_mut(&a).unwrap().tools = ToolState::new(Weapon::Smg, 0);
    let target = BlockPos::new(86, 128, 9); // x = 43 m, in front of a
    t.game.world.set_cell_raw(target, Cell::DIRT);
    let aim = [43.25, 64.25, 4.75];
    t.fire(a, aim);
    // Ten seconds of holding still (inputs keep flowing, as from a real client).
    for _ in 0..10 * 60 {
        t.input_at(a, aim, ToolInput::default(), 0);
    }
    t.fire(a, aim);
    for _ in 0..5 {
        t.input_at(a, aim, ToolInput::default(), 0);
    }
    t.fire(a, aim);
    assert!(t.game.world.is_solid(target), "the first hit faded");
    for _ in 0..5 {
        t.input_at(a, aim, ToolInput::default(), 0);
    }
    t.fire(a, aim);
    assert!(!t.game.world.is_solid(target));
}

#[test]
fn spade_breaks_a_block_in_two_hits_and_refunds() {
    let (mut t, a, _) = duel();
    t.game.players.get_mut(&a).unwrap().tools.blocks = 90;
    let target = BlockPos::new(83, 128, 9); // x = 41.5 m
    t.game.world.set_cell_raw(target, Cell::DIRT);
    let aim = [41.75, 64.25, 4.75];
    let swing = ToolInput {
        tool: Tool::Spade,
        primary: true,
        ..Default::default()
    };
    t.equip(a, Tool::Spade, aim);
    t.input_at(a, aim, swing, 0);
    assert!(t.game.world.is_solid(target));
    for _ in 0..12 {
        t.input_at(a, aim, swing, 0);
    }
    assert!(!t.game.world.is_solid(target));
    assert_eq!(t.game.players[&a].tools.blocks, 91);
}

#[test]
fn spade_digs_a_1x1x3_m_column() {
    let (mut t, a, _) = duel();
    // A thick wall from x = 42 m, 4–12 m high.
    for x in 84..90 {
        for y in 120..136 {
            for z in 8..24 {
                t.game
                    .world
                    .set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
            }
        }
    }
    let aim = [42.0, 64.25, 6.25];
    t.equip(a, Tool::Spade, aim);
    let dig = ToolInput {
        tool: Tool::Spade,
        secondary: true,
        ..Default::default()
    };
    t.input_at(a, aim, dig, 0);
    let mut removed = 0;
    for z in 8..20 {
        for y in 128..130 {
            for x in 84..86 {
                removed += !t.game.world.is_solid(BlockPos::new(x, y, z)) as usize;
            }
        }
    }
    assert_eq!(removed, 24);
}

#[test]
fn spade_hits_enemies_for_80() {
    let (mut t, a, b) = duel();
    t.put(b, 42.0, 64.0);
    t.equip(a, Tool::Spade, torso_of(42.0, 64.0));
    let swing = ToolInput {
        tool: Tool::Spade,
        primary: true,
        ..Default::default()
    };
    t.input_at(a, torso_of(42.0, 64.0), swing, 0);
    assert_eq!(t.health(b), 20);
}

fn place(t: &mut T, pid: PlayerId, aim: [f32; 3], fine: bool) {
    t.equip(pid, Tool::Block, aim);
    let tools = ToolInput {
        tool: Tool::Block,
        primary: true,
        fine,
        ..Default::default()
    };
    t.input_at(pid, aim, tools, 0);
}

#[test]
fn placing_a_1m_block_on_flat_ground() {
    let (mut t, a, _) = duel();
    place(&mut t, a, [43.2, 64.2, GROUND], false);
    let mut cube = Vec::new();
    for z in 8..10 {
        for y in 128..130 {
            for x in 86..88 {
                cube.push(BlockPos::new(x, y, z));
            }
        }
    }
    assert!(
        cube.iter().all(|c| t.game.world.is_solid(*c)),
        "1 m cube at 4–5 m height"
    );
    assert_eq!(t.game.players[&a].tools.blocks, 92);
    assert_eq!(
        t.game.world.block(cube[0]),
        Block::Solid(Rgb::from_hex(DEFAULT_BLOCK_COLOUR))
    );
}

#[test]
fn fine_placement_places_one_block() {
    let (mut t, a, _) = duel();
    place(&mut t, a, [43.2, 64.2, GROUND], true);
    assert_eq!(t.game.players[&a].tools.blocks, 99);
    assert!(t.game.world.is_solid(BlockPos::new(86, 128, 8)));
    assert!(!t.game.world.is_solid(BlockPos::new(87, 128, 8)));
}

#[test]
fn completing_a_partly_filled_cube_costs_only_empty_cells() {
    let (mut t, a, _) = duel();
    for c in [(86, 128, 8), (87, 128, 8), (86, 129, 8)] {
        t.game
            .world
            .set_cell_raw(BlockPos::new(c.0, c.1, c.2), Cell::DIRT);
    }
    // Aim at the top of one of those blocks: the target cell is in the same 1 m cube.
    place(&mut t, a, [43.2, 64.2, GROUND + 0.5], false);
    assert_eq!(t.game.players[&a].tools.blocks, 95);
}

#[test]
fn not_enough_stock_places_nothing() {
    let (mut t, a, _) = duel();
    t.game.players.get_mut(&a).unwrap().tools.blocks = 5;
    place(&mut t, a, [43.2, 64.2, GROUND], false);
    assert_eq!(t.game.players[&a].tools.blocks, 5);
    assert!(!t.game.world.is_solid(BlockPos::new(86, 128, 8)));
}

#[test]
fn cannot_build_inside_a_player() {
    let (mut t, a, _) = duel();
    place(&mut t, a, [40.2, 64.2, GROUND], false);
    assert_eq!(t.game.players[&a].tools.blocks, 100);
}

#[test]
fn out_of_reach_places_nothing() {
    let (mut t, a, _) = duel();
    place(&mut t, a, [47.0, 64.2, GROUND], false);
    assert_eq!(t.game.players[&a].tools.blocks, 100);
}

#[test]
fn picking_a_colour() {
    let (mut t, a, _) = duel();
    let red = BlockPos::new(84, 128, 9);
    t.game
        .world
        .set_cell_raw(red, Cell::Solid(Some(Rgb::from_hex(0xCC2222))));
    t.input_at(a, [42.25, 64.25, 4.75], ToolInput::default(), 0);
    t.send(a, ClientMsg::PickColour);
    assert_eq!(t.game.players[&a].tools.colour, 0xCC2222);
}

#[test]
fn lag_compensation_hits_where_the_shooter_saw_the_target() {
    let (mut t, a, b) = duel();
    // b stood at y = 64 until 6 ticks ago; now 2 m to the side.
    let now = t.game.tick;
    let p = t.game.players.get_mut(&b).unwrap();
    p.history.clear();
    for i in 0..10u32 {
        let y = if i < 4 { 64.0 } else { 66.0 };
        p.history.push_back(Past {
            tick: now - 9 + i,
            pos: [50.0, y, GROUND + 0.001],
            crouched: false,
            yaw: 0.0,
        });
    }
    p.body.pos = [50.0, 66.0, GROUND + 0.001];
    // The shooter saw b 7 ticks ago (≈ 117 ms) and aims there.
    t.input_at(a, torso_of(50.0, 64.0), gun(), 7);
    assert_eq!(t.health(b), 51);
}

#[test]
fn rewind_is_capped_at_250_ms() {
    let (mut t, a, b) = duel();
    let now = t.game.tick;
    let p = t.game.players.get_mut(&b).unwrap();
    p.history.clear();
    // At y = 64 only 30 ticks ago; since then at y = 66.
    p.history.push_back(Past {
        tick: now - 30,
        pos: [50.0, 64.0, GROUND + 0.001],
        crouched: false,
        yaw: 0.0,
    });
    for i in 0..15u32 {
        p.history.push_back(Past {
            tick: now - 14 + i,
            pos: [50.0, 66.0, GROUND + 0.001],
            crouched: false,
            yaw: 0.0,
        });
    }
    p.body.pos = [50.0, 66.0, GROUND + 0.001];
    t.input_at(a, torso_of(50.0, 64.0), gun(), 30);
    assert_eq!(
        t.health(b),
        100,
        "clamped to 250 ms, when b had already moved"
    );
}

#[test]
fn fallback_spawn_avoids_water() {
    let mut world = World::new(WorldSize::new(256, 256, 64)).unwrap();
    world.set_water_level(Some(7)).unwrap();
    for x in 0..256 {
        for y in 0..256 {
            // A lake covers the west half; dry land starts at x = 80 blocks (40 m).
            let cell = if x < 80 { Cell::Water } else { Cell::DIRT };
            for z in 2..8 {
                world.set_cell_raw(BlockPos::new(x, y, z), cell);
            }
        }
    }
    world.compact();
    let game = Game::new(
        MapFile::from_world(&world, MapMetadata::default()),
        GameConfig::default(),
    )
    .unwrap();
    let blue = game.spawn_point(0);
    assert_eq!(blue[0], 40.0, "nearest dry column east of the lake");
    assert!(
        game.world
            .block(BlockPos::containing([blue[0], blue[1], blue[2] - 0.1]))
            .is_solid()
    );
}
