//! The authoritative game: connections, handshake, world streaming, movement and broadcasting.
//!
//! Network-free and synchronous: transports feed it [`Frame`]s and drain [`Outgoing`] messages,
//! and a 60 Hz loop calls [`Game::tick`]. That keeps it testable and deterministic.

use std::collections::{BTreeMap, VecDeque};

use tokio::sync::mpsc::UnboundedSender;
use webspades_proto::{
    self as proto, BodyState, ClientMsg, InputFrame, PROTOCOL_VERSION, PlayerId, Reject,
    RemotePlayer, ServerMsg,
};
use webspades_sim::coords::{BLOCK_SIZE, CHUNK_SIZE, ChunkPos};
use webspades_sim::map::{ChunkBody, MapFile, encode_chunk};
use webspades_sim::movement::{self, MoveInput, MovementParams, PlayerBody};
use webspades_sim::{BlockPos, EditError, Rgb, World};

pub type ConnId = u64;

/// Ticks per second.
pub const TICK_RATE: u32 = 60;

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
struct Conn {
    out: UnboundedSender<Outgoing>,
    last_heard: u32,
    last_sent: u32,
    player: Option<PlayerId>,
}

#[derive(Debug)]
struct Stream {
    /// Index into the game's chunk order.
    cursor: usize,
    /// Whether to send original chunks (false when the client has the map cached).
    send_originals: bool,
}

#[derive(Debug)]
struct Player {
    conn: ConnId,
    name: String,
    body: PlayerBody,
    input: MoveInput,
    queue: VecDeque<(u32, InputFrame)>,
    next_seq: Option<u32>,
    ack: Option<u32>,
    /// Input budget: one input per tick plus a small burst, so clients can't speed up time.
    tokens: f32,
    stream: Option<Stream>,
    spawned: bool,
}

/// Burst of inputs a client may send ahead.
const INPUT_BURST: f32 = 6.0;
/// Most inputs simulated for one player in one tick.
const MAX_INPUTS_PER_TICK: usize = 3;

#[derive(Debug)]
pub struct Game {
    config: GameConfig,
    params: MovementParams,
    world: World,
    map: MapFile,
    original: BTreeMap<ChunkPos, ChunkBody>,
    /// Every chunk, nearest to the spawn first, with the count of those within the spawn radius.
    order: Vec<ChunkPos>,
    near_count: usize,
    spawn: [f32; 3],
    fog: u32,
    conns: BTreeMap<ConnId, Conn>,
    players: BTreeMap<PlayerId, Player>,
    tick: u32,
}

impl Game {
    pub fn new(map: MapFile, config: GameConfig) -> Result<Self, webspades_sim::map::MapError> {
        let (world, metadata, _) = map.clone().into_world()?;
        let spawn = choose_spawn(&world, &metadata);
        let mut order: Vec<ChunkPos> = world.chunks().map(|(p, _)| p).collect();
        let dist2 = |c: &ChunkPos| {
            let m = c.center();
            let d = [m[0] - spawn[0], m[1] - spawn[1], m[2] - spawn[2]];
            d[0] * d[0] + d[1] * d[1] + d[2] * d[2]
        };
        order.sort_by(|a, b| dist2(a).total_cmp(&dist2(b)).then(a.cmp(b)));
        // A chunk is "near" if any part of it may be within the radius.
        let reach = config.spawn_radius + CHUNK_SIZE as f32 * BLOCK_SIZE * 0.866;
        let near_count = order
            .iter()
            .take_while(|c| dist2(c) <= reach * reach)
            .count();
        Ok(Self {
            fog: metadata.fog_colour,
            original: map.chunks.iter().cloned().collect(),
            map,
            config,
            params: MovementParams::AOS,
            world,
            order,
            near_count,
            spawn,
            conns: BTreeMap::new(),
            players: BTreeMap::new(),
            tick: 0,
        })
    }

    pub fn world(&self) -> &World {
        &self.world
    }

    pub fn spawn_point(&self) -> [f32; 3] {
        self.spawn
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

    fn send(&mut self, id: ConnId, msg: &ServerMsg) -> usize {
        let frame = proto::encode(msg);
        let len = frame.len();
        if let Some(conn) = self.conns.get_mut(&id) {
            conn.last_sent = self.tick;
            let _ = conn.out.send(Outgoing::Frame(frame));
        }
        len
    }

    /// Send to every connection that has joined (including those still streaming).
    fn broadcast(&mut self, msg: &ServerMsg) {
        let frame = proto::encode(msg);
        let tick = self.tick;
        for conn in self.conns.values_mut().filter(|c| c.player.is_some()) {
            conn.last_sent = tick;
            let _ = conn.out.send(Outgoing::Frame(frame.clone()));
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
        match (joined, msg) {
            (None, ClientMsg::Hello { protocol, name }) => self.hello(id, protocol, &name),
            (None, _) => self.close(
                id,
                CloseReason::ProtocolError("expected hello first".into()),
            ),
            (Some(_), ClientMsg::Hello { .. }) => {
                self.close(id, CloseReason::ProtocolError("hello sent twice".into()))
            }
            (Some(pid), ClientMsg::MapStatus { cached }) => {
                let hash = self.map.header.content_hash;
                if let Some(p) = self.players.get_mut(&pid)
                    && p.stream.is_none()
                    && !p.spawned
                {
                    p.stream = Some(Stream {
                        cursor: 0,
                        send_originals: cached != Some(hash),
                    });
                }
            }
            (Some(pid), ClientMsg::Input { first_seq, frames }) => {
                if let Some(p) = self.players.get_mut(&pid).filter(|p| p.spawned) {
                    let next = *p.next_seq.get_or_insert(first_seq);
                    for (i, frame) in frames.into_iter().enumerate() {
                        let seq = first_seq.wrapping_add(i as u32);
                        let expected = p.next_seq.unwrap_or(next);
                        if seq == expected && p.queue.len() < 64 {
                            p.queue.push_back((seq, frame));
                            p.next_seq = Some(seq.wrapping_add(1));
                        }
                    }
                }
            }
            (Some(_), ClientMsg::KeepAlive) => {}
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
        let existing: Vec<(PlayerId, String, Option<[f32; 3]>)> = self
            .players
            .iter()
            .map(|(i, p)| (*i, p.name.clone(), p.spawned.then_some(p.body.pos)))
            .collect();
        for (other, other_name, spawned) in existing {
            self.send(
                id,
                &ServerMsg::PlayerJoined {
                    id: other,
                    name: other_name,
                },
            );
            if let Some(pos) = spawned {
                self.send(id, &ServerMsg::Spawned { id: other, pos });
            }
        }
        self.broadcast(&ServerMsg::PlayerJoined {
            id: pid,
            name: name.clone(),
        });
        self.conns.get_mut(&id).expect("connected").player = Some(pid);
        self.players.insert(
            pid,
            Player {
                conn: id,
                name,
                body: PlayerBody::new(self.spawn),
                input: MoveInput::default(),
                queue: VecDeque::new(),
                next_seq: None,
                ack: None,
                tokens: 0.0,
                stream: None,
                spawned: false,
            },
        );
    }

    /// Advance the game by one tick.
    pub fn tick(&mut self) {
        self.tick = self.tick.wrapping_add(1);
        self.stream_chunks();
        self.simulate();
        self.send_states();
        self.housekeeping();
    }

    fn stream_chunks(&mut self) {
        let pids: Vec<PlayerId> = self.players.keys().copied().collect();
        for pid in pids {
            let Some(stream) = self.players.get(&pid).and_then(|p| p.stream.as_ref()) else {
                continue;
            };
            let (mut cursor, originals) = (stream.cursor, stream.send_originals);
            let conn = self.players[&pid].conn;
            let mut budget = self.config.stream_bytes_per_tick;
            while cursor < self.order.len() && budget > 0 {
                let pos = self.order[cursor];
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
            let done = cursor >= self.order.len();
            let ready = cursor >= self.near_count;
            let player = self.players.get_mut(&pid).expect("listed");
            player.stream.as_mut().expect("streaming").cursor = cursor;
            if done {
                player.stream = None;
                self.send(conn, &ServerMsg::EndOfStream);
            }
            let player = self.players.get_mut(&pid).expect("listed");
            if ready && !player.spawned {
                player.spawned = true;
                player.body = PlayerBody::new(self.spawn);
                let pos = player.body.pos;
                self.broadcast(&ServerMsg::Spawned { id: pid, pos });
            }
        }
    }

    fn simulate(&mut self) {
        for player in self.players.values_mut().filter(|p| p.spawned) {
            player.tokens = (player.tokens + 1.0).min(INPUT_BURST);
            let mut done = 0;
            while done < MAX_INPUTS_PER_TICK && player.tokens >= 1.0 {
                let Some((seq, frame)) = player.queue.pop_front() else {
                    break;
                };
                player.input = frame.into();
                movement::tick(&self.world, &mut player.body, &player.input, &self.params);
                player.ack = Some(seq);
                player.tokens -= 1.0;
                done += 1;
            }
        }
    }

    fn send_states(&mut self) {
        let own: Vec<(ConnId, u32, BodyState)> = self
            .players
            .values()
            .filter_map(|p| Some((p.conn, p.ack?, p.body.into())))
            .collect();
        for (conn, ack, state) in own {
            self.send(conn, &ServerMsg::OwnState { ack, state });
        }
        if !self.tick.is_multiple_of(self.config.players_every) {
            return;
        }
        let all: Vec<RemotePlayer> = self
            .players
            .iter()
            .filter(|(_, p)| p.spawned)
            .map(|(id, p)| RemotePlayer::quantise(*id, &p.body, p.input.yaw, p.input.pitch))
            .collect();
        let receivers: Vec<(PlayerId, ConnId)> = self
            .players
            .iter()
            .filter(|(_, p)| p.spawned)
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
    }

    /// Place (`Some`) or remove (`None`) a block, broadcasting the result.
    pub fn edit_block(&mut self, pos: BlockPos, colour: Option<Rgb>) -> Result<(), EditError> {
        match colour {
            Some(c) => self.world.place_block(pos, c)?,
            None => {
                self.world.remove_block(pos)?;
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

/// The first team spawn area's center, or else the highest ground at the map center.
fn choose_spawn(world: &World, metadata: &webspades_sim::map::MapMetadata) -> [f32; 3] {
    if let Some(area) = metadata.spawns.iter().flat_map(|s| &s.areas).next() {
        return [
            (area.min[0] + area.max[0]) * 0.5,
            (area.min[1] + area.max[1]) * 0.5,
            area.min[2],
        ];
    }
    let size = world.size();
    let (x, y) = ((size.x / 2) as i32, (size.y / 2) as i32);
    let top = (0..size.z as i32)
        .rev()
        .find(|z| world.block(BlockPos::new(x, y, *z)) != webspades_sim::Block::Air)
        .unwrap_or(1);
    let c = BlockPos::new(x, y, top + 1).min_corner();
    [
        c[0] + BLOCK_SIZE * 0.5,
        c[1] + BLOCK_SIZE * 0.5,
        c[2] + 0.001,
    ]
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
            if game.players.values().any(|p| p.conn == id && p.spawned) {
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
        for pos in &game.order[..game.near_count] {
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
