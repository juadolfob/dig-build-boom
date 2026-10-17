//! The authoritative game: connections, handshake, world streaming, teams, movement, tools,
//! combat and broadcasting.
//!
//! Network-free and synchronous: transports feed it [`Frame`]s and drain [`Outgoing`] messages,
//! and a 60 Hz loop calls [`Game::tick`]. That keeps it testable and deterministic.

use std::collections::{BTreeMap, VecDeque};

use tokio::sync::mpsc::UnboundedSender;
use webspades_proto::{
    self as proto, BodyState, ClientMsg, InputFrame, KillCause, PROTOCOL_VERSION, PlayerId, Reject,
    RemotePlayer, ServerMsg,
};
use webspades_sim::coords::{BLOCK_SIZE, CHUNK_SIZE, ChunkPos};
use webspades_sim::map::{ChunkBody, MapFile, MapMetadata, encode_chunk};
use webspades_sim::movement::{self, MoveInput, MovementParams, PlayerBody};
use webspades_sim::tools::{ToolState, Weapon, rules};
use webspades_sim::{BlockPos, EditError, Rgb, World};

use crate::combat;

pub type ConnId = u64;

/// Ticks per second.
pub const TICK_RATE: u32 = 60;

/// Team colours: Blue, Green.
pub const TEAM_COLOURS: [u32; 2] = [0x2F5FE0, 0x3FB04F];

/// Default colour for new players' blocks: a neutral grey.
pub const DEFAULT_BLOCK_COLOUR: u32 = 0x7F7F7F;

/// Ticks of position history kept for lag compensation (16 = a little over 250 ms).
pub const HISTORY_TICKS: usize = 16;
/// Furthest back a shot may be checked (15 ticks = 250 ms).
pub const MAX_REWIND: u32 = 15;

/// A frame received from a transport.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Frame {
    Binary(Vec<u8>),
    /// WebSocket text frame: always a protocol error.
    Text,
}

/// What a transport should do for a connection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Outgoing {
    Frame(Vec<u8>),
    Close(CloseReason),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CloseReason {
    ProtocolError(String),
    Timeout,
    Rejected,
}

impl CloseReason {
    pub fn describe(&self) -> String {
        match self {
            CloseReason::ProtocolError(why) => format!("protocol error: {why}"),
            CloseReason::Timeout => "timeout".into(),
            CloseReason::Rejected => "rejected".into(),
        }
    }
}

#[derive(Debug, Clone)]
pub struct GameConfig {
    pub max_players: usize,
    /// Close connections after this many ticks without receiving anything (10 s).
    pub timeout_ticks: u32,
    /// Send a keep-alive after this many ticks without sending anything (1 s).
    pub keepalive_ticks: u32,
    /// Chunks within this distance (m) of the spawn must arrive before spawning.
    pub spawn_radius: f32,
    /// Bytes of chunk data sent per client per tick.
    pub stream_bytes_per_tick: usize,
    /// Other players' states are sent every this many ticks (2 → 30 Hz).
    pub players_every: u32,
}

impl Default for GameConfig {
    fn default() -> Self {
        Self {
            max_players: 32,
            timeout_ticks: 10 * TICK_RATE,
            keepalive_ticks: TICK_RATE,
            spawn_radius: 32.0,
            stream_bytes_per_tick: 64 * 1024,
            players_every: 2,
        }
    }
}

#[derive(Debug)]
pub(crate) struct Conn {
    out: UnboundedSender<Outgoing>,
    last_heard: u32,
    last_sent: u32,
    player: Option<PlayerId>,
}

#[derive(Debug)]
pub(crate) struct Stream {
    /// Index into the team's chunk order.
    cursor: usize,
    /// Whether to send original chunks (false when the client has the map cached).
    send_originals: bool,
    team: usize,
}

/// Waiting for the map, alive with health, or waiting to respawn.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Life {
    /// Joined but not spawned yet (map still streaming).
    Waiting,
    Alive {
        health: u8,
        protected_until: u32,
    },
    Dead {
        respawn_at: u32,
    },
}

/// One past position, for lag compensation.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct Past {
    pub tick: u32,
    pub pos: [f32; 3],
    pub crouched: bool,
    pub yaw: f32,
}

#[derive(Debug)]
pub(crate) struct Player {
    pub conn: ConnId,
    pub name: String,
    pub team: u8,
    pub body: PlayerBody,
    pub input: MoveInput,
    /// Queued inputs: sequence number, frame, and the server tick the client was showing.
    pub queue: VecDeque<(u32, InputFrame, u32)>,
    pub next_seq: Option<u32>,
    pub ack: Option<u32>,
    /// Input budget: one input per tick plus a small burst, so clients can't speed up time.
    pub tokens: f32,
    pub stream: Option<Stream>,
    pub life: Life,
    pub tools: ToolState,
    pub next_weapon: Weapon,
    pub history: VecDeque<Past>,
    /// Last tool and colour announced to others.
    pub shown: (u8, u32),
}

impl Player {
    pub fn alive(&self) -> bool {
        matches!(self.life, Life::Alive { .. })
    }

    pub fn health(&self) -> u8 {
        match self.life {
            Life::Alive { health, .. } => health,
            _ => 0,
        }
    }

    /// Where this player stood at `tick` (the newest entry at or before it, else the oldest).
    pub fn at(&self, tick: u32) -> Past {
        self.history
            .iter()
            .rev()
            .find(|p| p.tick <= tick)
            .or(self.history.front())
            .copied()
            .unwrap_or(Past {
                tick,
                pos: self.body.pos,
                crouched: self.body.crouched,
                yaw: self.input.yaw,
            })
    }
}

/// Burst of inputs a client may send ahead.
pub(crate) const INPUT_BURST: f32 = 6.0;
/// Most inputs simulated for one player in one tick.
const MAX_INPUTS_PER_TICK: usize = 3;

/// Where a team spawns and in which order its players receive the map.
#[derive(Debug)]
struct TeamSpawn {
    points: Vec<[f32; 3]>,
    order: Vec<ChunkPos>,
    near_count: usize,
}

#[derive(Debug)]
pub struct Game {
    pub(crate) config: GameConfig,
    pub(crate) params: MovementParams,
    pub(crate) world: World,
    map: MapFile,
    original: BTreeMap<ChunkPos, ChunkBody>,
    teams: [TeamSpawn; 2],
    next_spawn: [usize; 2],
    fog: u32,
    pub(crate) conns: BTreeMap<ConnId, Conn>,
    pub(crate) players: BTreeMap<PlayerId, Player>,
    pub(crate) tick: u32,
    /// Damaged blocks: damage and the tick of the last hit.
    pub(crate) block_damage: BTreeMap<BlockPos, (u8, u32)>,
}

impl Game {
    pub fn new(map: MapFile, config: GameConfig) -> Result<Self, webspades_sim::map::MapError> {
        let (world, metadata, _) = map.clone().into_world()?;
        let teams = [0u8, 1].map(|t| {
            let points = team_spawn_points(&world, &metadata, t);
            let (order, near_count) = streaming_order(&world, points[0], config.spawn_radius);
            TeamSpawn {
                points,
                order,
                near_count,
            }
        });
        Ok(Self {
            fog: metadata.fog_colour,
            original: map.chunks.iter().cloned().collect(),
            map,
            config,
            params: MovementParams::AOS,
            world,
            teams,
            next_spawn: [0, 0],
            conns: BTreeMap::new(),
            players: BTreeMap::new(),
            tick: 0,
            block_damage: BTreeMap::new(),
        })
    }

    pub fn world(&self) -> &World {
        &self.world
    }

    /// The first spawn point of a team.
    pub fn spawn_point(&self, team: u8) -> [f32; 3] {
        self.teams[team as usize & 1].points[0]
    }

    pub fn player_count(&self) -> usize {
        self.players.len()
    }

    pub fn connect(&mut self, id: ConnId, out: UnboundedSender<Outgoing>) {
        self.conns.insert(
            id,
            Conn {
                out,
                last_heard: self.tick,
                last_sent: self.tick,
                player: None,
            },
        );
    }

    pub fn disconnect(&mut self, id: ConnId) {
        let Some(conn) = self.conns.remove(&id) else {
            return;
        };
        if let Some(pid) = conn.player {
            self.players.remove(&pid);
            self.broadcast(&ServerMsg::PlayerLeft { id: pid });
        }
    }

    pub(crate) fn send(&mut self, id: ConnId, msg: &ServerMsg) -> usize {
        let frame = proto::encode(msg);
        let len = frame.len();
        if let Some(conn) = self.conns.get_mut(&id) {
            conn.last_sent = self.tick;
            let _ = conn.out.send(Outgoing::Frame(frame));
        }
        len
    }

    /// Send to every connection that has joined (including those still streaming).
    pub(crate) fn broadcast(&mut self, msg: &ServerMsg) {
        self.broadcast_except(msg, None);
    }

    pub(crate) fn broadcast_except(&mut self, msg: &ServerMsg, except: Option<ConnId>) {
        let frame = proto::encode(msg);
        let tick = self.tick;
        for (id, conn) in self.conns.iter_mut() {
            if conn.player.is_some() && Some(*id) != except {
                conn.last_sent = tick;
                let _ = conn.out.send(Outgoing::Frame(frame.clone()));
            }
        }
    }

    fn close(&mut self, id: ConnId, reason: CloseReason) {
        if let Some(conn) = self.conns.get(&id) {
            let _ = conn.out.send(Outgoing::Close(reason));
        }
        self.disconnect(id);
    }

    pub fn receive(&mut self, id: ConnId, frame: Frame) {
        let Some(conn) = self.conns.get_mut(&id) else {
            return;
        };
        conn.last_heard = self.tick;
        let joined = conn.player;
        let bytes = match frame {
            Frame::Text => {
                return self.close(
                    id,
                    CloseReason::ProtocolError("text frames are not allowed".into()),
                );
            }
            Frame::Binary(b) => b,
        };
        let msg = match proto::decode::<ClientMsg>(&bytes) {
            Ok(m) => m,
            Err(e) => return self.close(id, CloseReason::ProtocolError(e.to_string())),
        };
        let Some(pid) = joined else {
            return match msg {
                ClientMsg::Hello { protocol, name } => self.hello(id, protocol, &name),
                _ => self.close(
                    id,
                    CloseReason::ProtocolError("expected hello first".into()),
                ),
            };
        };
        match msg {
            ClientMsg::Hello { .. } => {
                self.close(id, CloseReason::ProtocolError("hello sent twice".into()))
            }
            ClientMsg::MapStatus { cached } => {
                let hash = self.map.header.content_hash;
                if let Some(p) = self.players.get_mut(&pid)
                    && p.stream.is_none()
                    && p.life == Life::Waiting
                {
                    p.stream = Some(Stream {
                        cursor: 0,
                        send_originals: cached != Some(hash),
                        team: p.team as usize,
                    });
                }
            }
            ClientMsg::Input {
                first_seq,
                view_tick,
                frames,
            } => {
                if let Some(p) = self.players.get_mut(&pid)
                    && p.life != Life::Waiting
                {
                    let next = *p.next_seq.get_or_insert(first_seq);
                    for (i, frame) in frames.into_iter().enumerate() {
                        let seq = first_seq.wrapping_add(i as u32);
                        let expected = p.next_seq.unwrap_or(next);
                        if seq == expected && p.queue.len() < 64 {
                            p.queue.push_back((seq, frame, view_tick));
                            p.next_seq = Some(seq.wrapping_add(1));
                        }
                    }
                }
            }
            ClientMsg::KeepAlive => {}
            ClientMsg::ChooseTeam { team } => self.choose_team(pid, team.min(1)),
            ClientMsg::ChooseWeapon { weapon } => {
                if let Some(p) = self.players.get_mut(&pid) {
                    p.next_weapon = Weapon::from_u8(weapon);
                }
            }
            ClientMsg::SetColour { rgb } => {
                if let Some(p) = self.players.get_mut(&pid) {
                    p.tools.colour = rgb & 0xFF_FFFF;
                }
            }
            ClientMsg::PickColour => combat::pick_colour(self, pid),
        }
    }

    fn hello(&mut self, id: ConnId, protocol: u16, raw_name: &str) {
        let reject = if protocol != PROTOCOL_VERSION {
            Some(Reject::VersionMismatch {
                expected: PROTOCOL_VERSION,
            })
        } else {
            match proto::validate_name(raw_name) {
                None => Some(Reject::InvalidName),
                Some(name) if self.players.values().any(|p| p.name == name) => {
                    Some(Reject::NameTaken)
                }
                Some(_) if self.players.len() >= self.config.max_players => {
                    Some(Reject::ServerFull)
                }
                Some(_) => None,
            }
        };
        if let Some(reject) = reject {
            self.send(id, &ServerMsg::Reject(reject));
            return self.close(id, CloseReason::Rejected);
        }
        let name = proto::validate_name(raw_name).expect("validated above");
        let pid = (0..=PlayerId::MAX)
            .find(|i| !self.players.contains_key(i))
            .expect("max_players is below 256");
        let counts = self.team_counts();
        let team = if counts[1] < counts[0] { 1 } else { 0 };

        self.send(
            id,
            &ServerMsg::Welcome {
                player_id: pid,
                map: self.map.header.clone(),
            },
        );
        if self.fog != self.map.header.metadata.fog_colour {
            self.send(id, &ServerMsg::FogColour { rgb: self.fog });
        }
        let existing: Vec<ServerMsg> = self
            .players
            .iter()
            .flat_map(|(i, p)| {
                let mut msgs = vec![ServerMsg::PlayerJoined {
                    id: *i,
                    name: p.name.clone(),
                    team: p.team,
                }];
                if p.alive() {
                    msgs.push(ServerMsg::Spawned {
                        id: *i,
                        pos: p.body.pos,
                        team: p.team,
                        weapon: p.tools.weapon.to_u8(),
                    });
                    msgs.push(ServerMsg::HeldTool {
                        id: *i,
                        tool: p.tools.tool.to_u8(),
                        colour: p.tools.colour,
                    });
                }
                msgs
            })
            .collect();
        for msg in existing {
            self.send(id, &msg);
        }
        self.broadcast(&ServerMsg::PlayerJoined {
            id: pid,
            name: name.clone(),
            team,
        });
        self.conns.get_mut(&id).expect("connected").player = Some(pid);
        let tools = ToolState::new(Weapon::Rifle, DEFAULT_BLOCK_COLOUR);
        self.players.insert(
            pid,
            Player {
                conn: id,
                name,
                team,
                body: PlayerBody::new(self.spawn_point(team)),
                input: MoveInput::default(),
                queue: VecDeque::new(),
                next_seq: None,
                ack: None,
                tokens: 0.0,
                stream: None,
                life: Life::Waiting,
                shown: (tools.tool.to_u8(), tools.colour),
                tools,
                next_weapon: Weapon::Rifle,
                history: VecDeque::with_capacity(HISTORY_TICKS),
            },
        );
    }

    pub(crate) fn team_counts(&self) -> [usize; 2] {
        let mut counts = [0, 0];
        for p in self.players.values() {
            counts[p.team as usize & 1] += 1;
        }
        counts
    }

    fn choose_team(&mut self, pid: PlayerId, team: u8) {
        let Some(p) = self.players.get_mut(&pid) else {
            return;
        };
        if p.team == team {
            return;
        }
        p.team = team;
        let was_alive = p.alive();
        self.broadcast(&ServerMsg::TeamChanged { id: pid, team });
        if was_alive {
            self.kill(pid, None, KillCause::TeamChange);
        }
    }

    /// Advance the game by one tick.
    pub fn tick(&mut self) {
        self.tick = self.tick.wrapping_add(1);
        self.stream_chunks();
        self.respawn_due();
        self.simulate();
        self.record_history();
        self.send_states();
        self.housekeeping();
    }

    fn stream_chunks(&mut self) {
        let pids: Vec<PlayerId> = self.players.keys().copied().collect();
        for pid in pids {
            let Some(stream) = self.players.get(&pid).and_then(|p| p.stream.as_ref()) else {
                continue;
            };
            let (mut cursor, originals, team) = (stream.cursor, stream.send_originals, stream.team);
            let conn = self.players[&pid].conn;
            let mut budget = self.config.stream_bytes_per_tick;
            let total = self.teams[team].order.len();
            while cursor < total && budget > 0 {
                let pos = self.teams[team].order[cursor];
                let wire = [pos.x as u16, pos.y as u16, pos.z as u16];
                if originals && let Some(body) = self.original.get(&pos).cloned() {
                    let sent = self.send(
                        conn,
                        &ServerMsg::Chunk {
                            pos: wire,
                            body,
                            original: true,
                        },
                    );
                    budget = budget.saturating_sub(sent);
                }
                if self.world.changed_since_load(pos) {
                    let chunk = self.world.chunk(pos).expect("chunk in order");
                    let body = encode_chunk(chunk);
                    let sent = self.send(
                        conn,
                        &ServerMsg::Chunk {
                            pos: wire,
                            body,
                            original: false,
                        },
                    );
                    budget = budget.saturating_sub(sent);
                }
                cursor += 1;
            }
            let done = cursor >= total;
            let ready = cursor >= self.teams[team].near_count;
            let player = self.players.get_mut(&pid).expect("listed");
            player.stream.as_mut().expect("streaming").cursor = cursor;
            if done {
                player.stream = None;
                self.send(conn, &ServerMsg::EndOfStream);
            }
            if ready && self.players[&pid].life == Life::Waiting {
                self.spawn(pid);
            }
        }
    }

    /// Put a player into the world at one of their team's spawn points, fully stocked.
    pub(crate) fn spawn(&mut self, pid: PlayerId) {
        let tick = self.tick;
        let Some(p) = self.players.get(&pid) else {
            return;
        };
        let team = p.team as usize & 1;
        let points = &self.teams[team].points;
        let pos = points[self.next_spawn[team] % points.len()];
        self.next_spawn[team] += 1;
        let p = self.players.get_mut(&pid).expect("checked");
        p.body = PlayerBody::new(pos);
        p.queue.clear();
        p.history.clear();
        p.tools = ToolState::new(p.next_weapon, p.tools.colour);
        p.life = Life::Alive {
            health: rules::MAX_HEALTH,
            protected_until: tick + rules::PROTECTION,
        };
        let msg = ServerMsg::Spawned {
            id: pid,
            pos,
            team: p.team,
            weapon: p.tools.weapon.to_u8(),
        };
        self.broadcast(&msg);
    }

    fn respawn_due(&mut self) {
        let now = self.tick;
        let due: Vec<PlayerId> = self
            .players
            .iter()
            .filter(|(_, p)| matches!(p.life, Life::Dead { respawn_at } if now >= respawn_at))
            .map(|(id, _)| *id)
            .collect();
        for pid in due {
            self.spawn(pid);
        }
    }

    /// Damage a player. Respects spawn protection; kills at 0 health.
    pub(crate) fn hurt(
        &mut self,
        victim: PlayerId,
        amount: u8,
        attacker: Option<PlayerId>,
        cause: KillCause,
        from: Option<[f32; 3]>,
    ) {
        let tick = self.tick;
        let Some(p) = self.players.get_mut(&victim) else {
            return;
        };
        let Life::Alive {
            health,
            protected_until,
        } = p.life
        else {
            return;
        };
        if tick < protected_until || amount == 0 {
            return;
        }
        let left = health.saturating_sub(amount);
        p.life = Life::Alive {
            health: left,
            protected_until,
        };
        let conn = p.conn;
        self.send(
            conn,
            &ServerMsg::Damaged {
                amount,
                health: left,
                from,
            },
        );
        if left == 0 {
            self.kill(victim, attacker, cause);
        }
    }

    /// A player dies: announce it and start the respawn timer.
    pub(crate) fn kill(&mut self, victim: PlayerId, killer: Option<PlayerId>, cause: KillCause) {
        let respawn_at = self.tick + rules::RESPAWN;
        if let Some(p) = self.players.get_mut(&victim) {
            p.life = Life::Dead { respawn_at };
            p.queue.clear();
        }
        self.broadcast(&ServerMsg::Killed {
            killer,
            victim,
            cause,
        });
    }

    fn simulate(&mut self) {
        let pids: Vec<PlayerId> = self.players.keys().copied().collect();
        for pid in pids {
            let mut done = 0;
            while let Some(p) = self.players.get_mut(&pid) {
                if p.life == Life::Waiting {
                    break;
                }
                if done == 0 {
                    p.tokens = (p.tokens + 1.0).min(INPUT_BURST);
                }
                if done >= MAX_INPUTS_PER_TICK || p.tokens < 1.0 {
                    break;
                }
                let Some((seq, frame, view_tick)) = p.queue.pop_front() else {
                    break;
                };
                p.tokens -= 1.0;
                p.ack = Some(seq);
                done += 1;
                if !p.alive() {
                    continue;
                }
                p.input = frame.into();
                let landing =
                    movement::tick(&self.world, &mut p.body, &p.input, &self.params).landing;
                if let Some(l) = landing
                    && l.fall_damage >= 1.0
                {
                    let dmg = l.fall_damage.min(255.0) as u8;
                    self.hurt(pid, dmg, None, KillCause::Fall, None);
                }
                let Some(p) = self.players.get_mut(&pid).filter(|p| p.alive()) else {
                    continue;
                };
                if let Some(action) = p.tools.tick(seq as u64, frame.tools()) {
                    combat::act(self, pid, seq, view_tick, action);
                }
            }
        }
    }

    fn record_history(&mut self) {
        let tick = self.tick;
        for p in self.players.values_mut().filter(|p| p.alive()) {
            if p.history.len() == HISTORY_TICKS {
                p.history.pop_front();
            }
            p.history.push_back(Past {
                tick,
                pos: p.body.pos,
                crouched: p.body.crouched,
                yaw: p.input.yaw,
            });
        }
    }

    fn send_states(&mut self) {
        let own: Vec<(ConnId, ServerMsg)> = self
            .players
            .values()
            .filter_map(|p| {
                Some((
                    p.conn,
                    ServerMsg::OwnState {
                        ack: p.ack?,
                        state: BodyState::from(p.body),
                        tools: p.tools,
                        health: p.health(),
                    },
                ))
            })
            .collect();
        for (conn, msg) in own {
            self.send(conn, &msg);
        }
        // Tool or colour changes are announced; tools also travel with player updates.
        let held_changes: Vec<ServerMsg> = self
            .players
            .iter_mut()
            .filter(|(_, p)| p.alive())
            .filter_map(|(id, p)| {
                let now = (p.tools.tool.to_u8(), p.tools.colour);
                (now != p.shown).then(|| {
                    p.shown = now;
                    ServerMsg::HeldTool {
                        id: *id,
                        tool: now.0,
                        colour: now.1,
                    }
                })
            })
            .collect();
        for msg in held_changes {
            self.broadcast(&msg);
        }
        if !self.tick.is_multiple_of(self.config.players_every) {
            return;
        }
        let all: Vec<RemotePlayer> = self
            .players
            .iter()
            .filter(|(_, p)| p.alive())
            .map(|(id, p)| {
                RemotePlayer::quantise(
                    *id,
                    &p.body,
                    p.input.yaw,
                    p.input.pitch,
                    p.tools.tool.to_u8(),
                )
            })
            .collect();
        let receivers: Vec<(PlayerId, ConnId)> = self
            .players
            .iter()
            .filter(|(_, p)| p.life != Life::Waiting)
            .map(|(id, p)| (*id, p.conn))
            .collect();
        for (me, conn) in receivers {
            let players = all.iter().filter(|r| r.id != me).copied().collect();
            self.send(
                conn,
                &ServerMsg::Players {
                    tick: self.tick,
                    players,
                },
            );
        }
    }

    fn housekeeping(&mut self) {
        let tick = self.tick;
        let timed_out: Vec<ConnId> = self
            .conns
            .iter()
            .filter(|(_, c)| tick.wrapping_sub(c.last_heard) >= self.config.timeout_ticks)
            .map(|(id, _)| *id)
            .collect();
        for id in timed_out {
            self.close(id, CloseReason::Timeout);
        }
        let idle: Vec<ConnId> = self
            .conns
            .iter()
            .filter(|(_, c)| tick.wrapping_sub(c.last_sent) >= self.config.keepalive_ticks)
            .map(|(id, _)| *id)
            .collect();
        for id in idle {
            self.send(id, &ServerMsg::KeepAlive);
        }
        self.block_damage
            .retain(|_, (_, last)| tick.wrapping_sub(*last) < rules::BLOCK_HEAL);
    }

    /// Place (`Some`) or remove (`None`) a block, broadcasting the result.
    pub fn edit_block(&mut self, pos: BlockPos, colour: Option<Rgb>) -> Result<(), EditError> {
        match colour {
            Some(c) => self.world.place_block(pos, c)?,
            None => {
                self.world.remove_block(pos)?;
                self.block_damage.remove(&pos);
            }
        }
        self.world.take_changed();
        let cell = self.world.cell(pos).into();
        self.broadcast(&ServerMsg::BlockChange {
            pos: [pos.x as u16, pos.y as u16, pos.z as u16],
            cell,
        });
        Ok(())
    }

    /// Change the fog colour for everyone.
    pub fn set_fog(&mut self, rgb: u32) {
        self.fog = rgb;
        self.broadcast(&ServerMsg::FogColour { rgb });
    }
}

/// Every chunk ordered nearest to `spawn` first, and how many of them may lie within `radius`.
fn streaming_order(world: &World, spawn: [f32; 3], radius: f32) -> (Vec<ChunkPos>, usize) {
    let mut order: Vec<ChunkPos> = world.chunks().map(|(p, _)| p).collect();
    let dist2 = |c: &ChunkPos| {
        let m = c.center();
        let d = [m[0] - spawn[0], m[1] - spawn[1], m[2] - spawn[2]];
        d[0] * d[0] + d[1] * d[1] + d[2] * d[2]
    };
    order.sort_by(|a, b| dist2(a).total_cmp(&dist2(b)).then(a.cmp(b)));
    // A chunk is "near" if any part of it may be within the radius.
    let reach = radius + CHUNK_SIZE as f32 * BLOCK_SIZE * 0.866;
    let near_count = order
        .iter()
        .take_while(|c| dist2(c) <= reach * reach)
        .count();
    (order, near_count)
}

/// Spawn points for a team: the centres of its spawn areas from the map, or else the highest
/// standing spot on the map's centre line in the west (Blue) or east (Green) quarter.
fn team_spawn_points(world: &World, metadata: &MapMetadata, team: u8) -> Vec<[f32; 3]> {
    let from_map: Vec<[f32; 3]> = metadata
        .spawns
        .iter()
        .filter(|s| s.team == team)
        .flat_map(|s| &s.areas)
        .map(|a| {
            [
                (a.min[0] + a.max[0]) * 0.5,
                (a.min[1] + a.max[1]) * 0.5,
                a.min[2],
            ]
        })
        .collect();
    if !from_map.is_empty() {
        return from_map;
    }
    let size = world.size();
    let x = if team == 0 {
        size.x / 4
    } else {
        size.x * 3 / 4
    } as i32;
    let y = (size.y / 2) as i32;
    vec![dry_spot_near(world, x, y)]
}

/// The nearest column to (x, y), searching outward in rings, whose top is solid ground (not
/// water), as a standing position. Falls back to (x, y) itself.
fn dry_spot_near(world: &World, x: i32, y: i32) -> [f32; 3] {
    let size = world.size();
    let dry = |cx: i32, cy: i32| {
        if cx < 0 || cy < 0 || cx as u32 >= size.x || cy as u32 >= size.y {
            return false;
        }
        let top = (0..size.z as i32)
            .rev()
            .find(|z| world.block(BlockPos::new(cx, cy, *z)) != webspades_sim::Block::Air);
        top.is_some_and(|z| world.block(BlockPos::new(cx, cy, z)).is_solid())
    };
    let max_radius = size.x.max(size.y) as i32;
    for r in 0..max_radius {
        for d in -r..=r {
            for (cx, cy) in [
                (x + d, y - r),
                (x + d, y + r),
                (x - r, y + d),
                (x + r, y + d),
            ] {
                if dry(cx, cy) {
                    return highest_standing_spot(world, cx, cy);
                }
            }
        }
    }
    highest_standing_spot(world, x, y)
}

/// Bottom-centre position standing on the highest non-air block of column (x, y).
pub(crate) fn highest_standing_spot(world: &World, x: i32, y: i32) -> [f32; 3] {
    let top = (0..world.size().z as i32)
        .rev()
        .find(|z| world.block(BlockPos::new(x, y, *z)) != webspades_sim::Block::Air)
        .unwrap_or(1);
    let c = BlockPos::new(x, y, top + 1).min_corner();
    [c[0], c[1], c[2] + 0.001]
}
#[cfg(test)]
mod tests {
    use super::*;
    use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};
    use webspades_sim::block::Cell;
    use webspades_sim::map::MapMetadata;
    use webspades_sim::{World, WorldSize};

    fn test_map() -> MapFile {
        let mut world = World::new(WorldSize::new(256, 256, 64)).unwrap();
        for x in 0..256 {
            for y in 0..256 {
                for z in 2..8 {
                    world.set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
                }
            }
        }
        world.compact();
        MapFile::from_world(&world, MapMetadata::default())
    }

    struct Client {
        id: ConnId,
        rx: UnboundedReceiver<Outgoing>,
    }

    impl Client {
        fn drain(&mut self) -> Vec<Outgoing> {
            let mut out = Vec::new();
            while let Ok(o) = self.rx.try_recv() {
                out.push(o);
            }
            out
        }

        fn messages(&mut self) -> Vec<ServerMsg> {
            self.drain()
                .into_iter()
                .filter_map(|o| match o {
                    Outgoing::Frame(f) => Some(proto::decode(&f).unwrap()),
                    Outgoing::Close(_) => None,
                })
                .collect()
        }
    }

    fn connect(game: &mut Game, id: ConnId) -> Client {
        let (tx, rx) = unbounded_channel();
        game.connect(id, tx);
        Client { id, rx }
    }

    fn send(game: &mut Game, c: &Client, msg: ClientMsg) {
        game.receive(c.id, Frame::Binary(proto::encode(&msg)));
    }

    fn hello(name: &str) -> ClientMsg {
        ClientMsg::Hello {
            protocol: PROTOCOL_VERSION,
            name: name.into(),
        }
    }

    fn join(game: &mut Game, id: ConnId, name: &str) -> Client {
        let mut c = connect(game, id);
        send(game, &c, hello(name));
        send(game, &c, ClientMsg::MapStatus { cached: None });
        for _ in 0..200 {
            game.tick();
            if game.players.values().any(|p| p.conn == id && p.alive()) {
                break;
            }
        }
        c.drain();
        c
    }

    #[test]
    fn hello_first() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        let mut c = connect(&mut game, 1);
        send(&mut game, &c, ClientMsg::KeepAlive);
        assert!(matches!(
            c.drain().last(),
            Some(Outgoing::Close(CloseReason::ProtocolError(_)))
        ));
    }

    #[test]
    fn text_frame_closes() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        let mut c = connect(&mut game, 1);
        game.receive(1, Frame::Text);
        assert!(matches!(
            c.drain().last(),
            Some(Outgoing::Close(CloseReason::ProtocolError(_)))
        ));
    }

    #[test]
    fn rejections() {
        let config = GameConfig {
            max_players: 1,
            ..Default::default()
        };
        let mut game = Game::new(test_map(), config).unwrap();
        let mut old = connect(&mut game, 1);
        send(
            &mut game,
            &old,
            ClientMsg::Hello {
                protocol: 0,
                name: "a".into(),
            },
        );
        assert_eq!(
            old.messages(),
            vec![ServerMsg::Reject(Reject::VersionMismatch {
                expected: PROTOCOL_VERSION
            })]
        );

        let _a = join(&mut game, 2, "Deuce");
        let mut dup = connect(&mut game, 3);
        send(&mut game, &dup, hello(" Deuce "));
        assert_eq!(dup.messages(), vec![ServerMsg::Reject(Reject::NameTaken)]);

        let mut full = connect(&mut game, 4);
        send(&mut game, &full, hello("Other"));
        assert_eq!(full.messages(), vec![ServerMsg::Reject(Reject::ServerFull)]);
    }

    #[test]
    fn welcome_and_spawn_after_nearby_chunks() {
        let mut game = Game::new(
            test_map(),
            GameConfig {
                stream_bytes_per_tick: 1,
                ..Default::default()
            },
        )
        .unwrap();
        let mut c = connect(&mut game, 1);
        send(&mut game, &c, hello("Deuce"));
        let msgs = c.messages();
        assert!(matches!(&msgs[0], ServerMsg::Welcome { player_id: 0, .. }));
        send(&mut game, &c, ClientMsg::MapStatus { cached: None });
        let mut received = std::collections::BTreeSet::new();
        let mut before_spawn = None;
        for _ in 0..1000 {
            game.tick();
            for m in c.messages() {
                match m {
                    ServerMsg::Chunk { pos, .. } => {
                        received.insert(ChunkPos::new(pos[0] as i32, pos[1] as i32, pos[2] as i32));
                    }
                    ServerMsg::Spawned { id: 0, .. } => before_spawn = Some(received.clone()),
                    _ => {}
                }
            }
        }
        let before_spawn = before_spawn.expect("spawned");
        let team = &game.teams[0];
        for pos in &team.order[..team.near_count] {
            if game.original.contains_key(pos) {
                assert!(before_spawn.contains(pos), "{pos:?} arrived after spawning");
            }
        }
        // Not everything had arrived yet when spawning; everything arrives eventually.
        assert!(before_spawn.len() < game.original.len());
        assert_eq!(received.len(), game.original.len());
    }

    #[test]
    fn cached_map_gets_only_changed_chunks() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        game.edit_block(BlockPos::new(10, 10, 20), Some(Rgb::new(1, 2, 3)))
            .unwrap();
        game.edit_block(BlockPos::new(200, 200, 5), None).unwrap();
        let hash = game.map.header.content_hash;
        let mut c = connect(&mut game, 1);
        send(&mut game, &c, hello("Deuce"));
        send(&mut game, &c, ClientMsg::MapStatus { cached: Some(hash) });
        let mut sent = Vec::new();
        for _ in 0..10 {
            game.tick();
            for m in c.messages() {
                if let ServerMsg::Chunk { pos, original, .. } = m {
                    sent.push((pos, original));
                }
            }
        }
        sent.sort();
        assert_eq!(sent, vec![([0, 0, 0], false), ([6, 6, 0], false)]);
    }

    #[test]
    fn inputs_move_the_player_and_are_acknowledged() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        let mut c = join(&mut game, 1, "Deuce");
        let start = game.players[&0].body.pos;
        let fwd = InputFrame::from(MoveInput {
            forward: true,
            ..Default::default()
        });
        for seq in 0..60u32 {
            send(
                &mut game,
                &c,
                ClientMsg::Input {
                    view_tick: 0,
                    first_seq: seq,
                    frames: vec![fwd],
                },
            );
            game.tick();
        }
        let msgs = c.messages();
        let last_ack = msgs
            .iter()
            .filter_map(|m| match m {
                ServerMsg::OwnState { ack, .. } => Some(*ack),
                _ => None,
            })
            .next_back();
        assert_eq!(last_ack, Some(59));
        assert!(game.players[&0].body.pos[0] > start[0] + 3.0);
    }

    #[test]
    fn client_cannot_speed_up_time() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        let c = join(&mut game, 1, "Cheater");
        let fwd = InputFrame::from(MoveInput {
            forward: true,
            sprint: true,
            ..Default::default()
        });
        let start = game.players[&0].body.pos;
        // Ten inputs per tick for one second.
        for tick in 0..60u32 {
            send(
                &mut game,
                &c,
                ClientMsg::Input {
                    view_tick: 0,
                    first_seq: tick * 10,
                    frames: vec![fwd; 10],
                },
            );
            game.tick();
        }
        let moved = game.players[&0].body.pos[0] - start[0];
        // An honest sprinter covers well under 10.4 m in a second; allow the burst.
        assert!(moved < 10.4 * (1.0 + INPUT_BURST / 60.0), "moved {moved}");
    }

    #[test]
    fn block_change_reaches_streaming_client() {
        let mut game = Game::new(
            test_map(),
            GameConfig {
                stream_bytes_per_tick: 1,
                ..Default::default()
            },
        )
        .unwrap();
        let mut c = connect(&mut game, 1);
        send(&mut game, &c, hello("Deuce"));
        send(&mut game, &c, ClientMsg::MapStatus { cached: None });
        game.tick();
        c.drain();
        game.edit_block(BlockPos::new(100, 100, 30), Some(Rgb::new(9, 9, 9)))
            .unwrap();
        assert!(
            c.messages()
                .iter()
                .any(|m| matches!(m, ServerMsg::BlockChange { .. }))
        );
    }

    #[test]
    fn silent_client_times_out() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        let mut c = join(&mut game, 1, "Deuce");
        for _ in 0..(10 * TICK_RATE) {
            game.tick();
        }
        assert!(c.drain().contains(&Outgoing::Close(CloseReason::Timeout)));
        assert_eq!(game.player_count(), 0);
    }

    #[test]
    fn keepalive_sent_when_idle() {
        let mut game = Game::new(test_map(), GameConfig::default()).unwrap();
        let mut c = connect(&mut game, 1);
        for _ in 0..TICK_RATE {
            game.tick();
        }
        assert!(c.messages().contains(&ServerMsg::KeepAlive));
    }

    #[test]
    fn bandwidth_at_64_players() {
        let mut game = Game::new(
            test_map(),
            GameConfig {
                max_players: 64,
                ..Default::default()
            },
        )
        .unwrap();
        let mut clients: Vec<Client> = (0..64)
            .map(|i| join(&mut game, i, &format!("p{i}")))
            .collect();
        let mut player_bytes = 0usize;
        for seq in 0..(TICK_RATE * 60) {
            for (i, c) in clients.iter().enumerate() {
                let frame = InputFrame::from(MoveInput {
                    forward: true,
                    sprint: seq % 120 < 60,
                    left: i % 2 == 0,
                    jump: seq % 90 == 0,
                    yaw: (i as f32) * 0.1 + seq as f32 * 0.01,
                    ..Default::default()
                });
                send(
                    &mut game,
                    c,
                    ClientMsg::Input {
                        view_tick: 0,
                        first_seq: seq,
                        frames: vec![frame],
                    },
                );
            }
            game.tick();
            for o in clients[0].drain() {
                if let Outgoing::Frame(f) = o
                    && matches!(
                        proto::decode::<ServerMsg>(&f),
                        Ok(ServerMsg::Players { .. })
                    )
                {
                    player_bytes += f.len();
                }
            }
            for c in &mut clients[1..] {
                c.drain();
            }
        }
        let per_second = player_bytes as f64 / 60.0;
        assert!(per_second <= 64.0 * 1024.0, "{per_second} B/s");
    }
}

#[cfg(test)]
#[path = "combat_tests.rs"]
mod combat_tests;
