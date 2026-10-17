//! Client-side game state, independent of transport and rendering: the world copy, prediction
//! and reconciliation of the local player, interpolation of others, and map caching.

use std::collections::{BTreeMap, BTreeSet, VecDeque};

use webspades_proto::{
    BodyState, ClientMsg, INPUT_REDUNDANCY, InputFrame, PROTOCOL_VERSION, PlayerId, Reject,
    RemotePlayer, ServerMsg,
};
use webspades_sim::coords::ChunkPos;
use webspades_sim::map::{ChunkBody, ContentHash, MapFile, MapHeader, decode_chunk};
use webspades_sim::movement::{self, MoveInput, MovementParams, PlayerBody, TICK};
use webspades_sim::{BlockPos, World, WorldSize};

/// Corrections are blended over this long (s).
pub const CORRECTION_TIME: f32 = 0.1;
/// Other players are drawn this many server ticks behind the newest update.
const INTERP_DELAY_TICKS: f32 = 6.0;

#[derive(Debug, Clone, PartialEq)]
pub enum Phase {
    Handshake,
    /// Waiting for the app to say whether the map is cached.
    NeedMapStatus(ContentHash),
    Loading {
        chunks: usize,
    },
    Playing,
    Rejected(Reject),
}

#[derive(Debug)]
pub struct Remote {
    pub name: String,
    pub spawned: bool,
    snapshots: VecDeque<(u32, RemotePlayer)>,
}

/// Where to draw another player this frame.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RemoteView {
    pub id: PlayerId,
    pub pos: [f32; 3],
    pub yaw: f32,
    pub pitch: f32,
    pub crouched: bool,
}

#[derive(Debug)]
pub struct Session {
    pub phase: Phase,
    pub id: Option<PlayerId>,
    pub header: Option<MapHeader>,
    pub world: Option<World>,
    pub fog: u32,
    pub body: PlayerBody,
    pub remotes: BTreeMap<PlayerId, Remote>,
    params: MovementParams,
    next_seq: u32,
    pending: VecDeque<(u32, InputFrame)>,
    correction: [f32; 3],
    correction_left: f32,
    originals: Vec<(ChunkPos, ChunkBody)>,
    loaded_from_cache: bool,
    end_of_stream: bool,
    latest_tick: Option<u32>,
    render_tick: f32,
    outbox: Vec<ClientMsg>,
    since_sent: f32,
    dirty: BTreeSet<ChunkPos>,
    map_to_cache: Option<(ContentHash, Vec<u8>)>,
}

impl Session {
    pub fn new(name: &str) -> Self {
        Self {
            phase: Phase::Handshake,
            id: None,
            header: None,
            world: None,
            fog: webspades_sim::map::DEFAULT_FOG.to_hex(),
            body: PlayerBody::new([0.0; 3]),
            remotes: BTreeMap::new(),
            params: MovementParams::AOS,
            next_seq: 0,
            pending: VecDeque::new(),
            correction: [0.0; 3],
            correction_left: 0.0,
            originals: Vec::new(),
            loaded_from_cache: false,
            end_of_stream: false,
            latest_tick: None,
            render_tick: 0.0,
            outbox: vec![ClientMsg::Hello {
                protocol: PROTOCOL_VERSION,
                name: name.to_owned(),
            }],
            since_sent: 0.0,
            dirty: BTreeSet::new(),
            map_to_cache: None,
        }
    }

    pub fn params(&self) -> &MovementParams {
        &self.params
    }

    /// Messages to send now.
    pub fn take_outbox(&mut self) -> Vec<ClientMsg> {
        if !self.outbox.is_empty() {
            self.since_sent = 0.0;
        }
        std::mem::take(&mut self.outbox)
    }

    /// Chunks whose mesh must be rebuilt.
    pub fn take_dirty(&mut self) -> Vec<ChunkPos> {
        std::mem::take(&mut self.dirty).into_iter().collect()
    }

    /// A complete original map ready to be saved in the cache.
    pub fn take_map_to_cache(&mut self) -> Option<(ContentHash, Vec<u8>)> {
        self.map_to_cache.take()
    }

    /// Answer [`Phase::NeedMapStatus`] with the cached map bytes, if the cache has them.
    pub fn map_status(&mut self, cached: Option<&[u8]>) {
        let Phase::NeedMapStatus(hash) = self.phase.clone() else {
            return;
        };
        let loaded = cached
            .and_then(|b| MapFile::parse(b).ok())
            .and_then(|f| f.into_world().ok())
            .filter(|(_, _, h)| *h == hash);
        match loaded {
            Some((world, _, _)) => {
                self.loaded_from_cache = true;
                self.mark_all_dirty(&world);
                self.world = Some(world);
                self.outbox
                    .push(ClientMsg::MapStatus { cached: Some(hash) });
            }
            None => self.outbox.push(ClientMsg::MapStatus { cached: None }),
        }
        self.phase = Phase::Loading { chunks: 0 };
    }

    fn mark_all_dirty(&mut self, world: &World) {
        for (pos, chunk) in world.chunks() {
            if !chunk.is_all_air() {
                self.dirty.insert(pos);
            }
        }
    }

    fn mark_dirty_around(&mut self, block: BlockPos) {
        let Some(world) = &self.world else { return };
        for n in std::iter::once(block).chain(block.neighbours()) {
            if world.size().contains(n) {
                self.dirty.insert(n.chunk());
            }
        }
    }

    pub fn handle(&mut self, msg: ServerMsg) {
        match msg {
            ServerMsg::Welcome { player_id, map } => {
                self.id = Some(player_id);
                let [x, y, z] = map.size;
                let mut world = World::new(WorldSize::new(x, y, z)).ok();
                if let Some(w) = &mut world {
                    let _ = w.set_water_level(map.water_level);
                }
                self.world = world;
                self.fog = map.metadata.fog_colour;
                self.phase = Phase::NeedMapStatus(map.content_hash);
                self.header = Some(map);
            }
            ServerMsg::Reject(r) => self.phase = Phase::Rejected(r),
            ServerMsg::PlayerJoined { id, name } => {
                self.remotes.insert(
                    id,
                    Remote {
                        name,
                        spawned: false,
                        snapshots: VecDeque::new(),
                    },
                );
            }
            ServerMsg::PlayerLeft { id } => {
                self.remotes.remove(&id);
            }
            ServerMsg::Chunk {
                pos,
                body,
                original,
            } => {
                let pos = ChunkPos::new(pos[0] as i32, pos[1] as i32, pos[2] as i32);
                let Ok(chunk) = decode_chunk(&body) else {
                    return;
                };
                if let Some(world) = &mut self.world {
                    world.set_chunk_raw(pos, chunk);
                    world.take_changed();
                    // Neighbouring meshes see this chunk's border too.
                    for d in [
                        [0, 0, 0],
                        [-1, 0, 0],
                        [0, -1, 0],
                        [0, 0, -1],
                        [1, 0, 0],
                        [0, 1, 0],
                        [0, 0, 1],
                    ] {
                        let n = ChunkPos::new(pos.x + d[0], pos.y + d[1], pos.z + d[2]);
                        if world.size().contains_chunk(n) {
                            self.dirty.insert(n);
                        }
                    }
                }
                if original && !self.loaded_from_cache {
                    self.originals.push((pos, body));
                }
                if let Phase::Loading { chunks } = &mut self.phase {
                    *chunks += 1;
                }
            }
            ServerMsg::EndOfStream => {
                self.end_of_stream = true;
                self.prepare_cache();
            }
            ServerMsg::Spawned { id, pos } => {
                if Some(id) == self.id {
                    self.body = PlayerBody::new(pos);
                    self.pending.clear();
                    self.phase = Phase::Playing;
                } else if let Some(r) = self.remotes.get_mut(&id) {
                    r.spawned = true;
                    r.snapshots.clear();
                }
            }
            ServerMsg::OwnState { ack, state } => self.reconcile(ack, state),
            ServerMsg::Players { tick, players } => {
                if self.latest_tick.is_none() {
                    self.render_tick = tick as f32 - INTERP_DELAY_TICKS;
                }
                self.latest_tick = Some(self.latest_tick.map_or(tick, |t| t.max(tick)));
                for p in players {
                    if let Some(r) = self.remotes.get_mut(&p.id) {
                        r.spawned = true;
                        r.snapshots.push_back((tick, p));
                        while r.snapshots.len() > 32 {
                            r.snapshots.pop_front();
                        }
                    }
                }
            }
            ServerMsg::BlockChange { pos, cell } => {
                let pos = BlockPos::new(pos[0] as i32, pos[1] as i32, pos[2] as i32);
                if let Some(world) = &mut self.world {
                    world.set_cell_raw(pos, cell.into());
                    world.take_changed();
                }
                self.mark_dirty_around(pos);
            }
            ServerMsg::FogColour { rgb } => self.fog = rgb,
            ServerMsg::KeepAlive => {}
        }
    }

    fn prepare_cache(&mut self) {
        if self.loaded_from_cache || self.originals.is_empty() {
            return;
        }
        let Some(header) = self.header.clone() else {
            return;
        };
        let hash = header.content_hash;
        let mut chunks = std::mem::take(&mut self.originals);
        chunks.sort_by_key(|(p, _)| (p.z, p.y, p.x));
        let file = MapFile { header, chunks };
        let bytes = file.to_bytes();
        // Only cache what verifies: a map is cached exactly as the server's original.
        if MapFile::parse(&bytes)
            .and_then(|f| f.into_world())
            .is_ok_and(|(_, _, h)| h == hash)
        {
            self.map_to_cache = Some((hash, bytes));
        }
    }

    /// Run one fixed tick of local prediction with this tick's input.
    pub fn fixed_tick(&mut self, input: MoveInput) {
        if self.phase != Phase::Playing {
            return;
        }
        let Some(world) = &self.world else { return };
        let seq = self.next_seq;
        self.next_seq = self.next_seq.wrapping_add(1);
        let frame = InputFrame::from(input);
        // Predict with exactly what the server will see.
        movement::tick(world, &mut self.body, &MoveInput::from(frame), &self.params);
        self.pending.push_back((seq, frame));
        let recent: Vec<(u32, InputFrame)> = self
            .pending
            .iter()
            .rev()
            .take(INPUT_REDUNDANCY)
            .rev()
            .copied()
            .collect();
        self.outbox.push(ClientMsg::Input {
            first_seq: recent[0].0,
            frames: recent.iter().map(|(_, f)| *f).collect(),
        });
        self.render_tick += 1.0;
    }

    fn reconcile(&mut self, ack: u32, state: BodyState) {
        let Some(world) = &self.world else { return };
        let before = self.render_position();
        while self
            .pending
            .front()
            .is_some_and(|(seq, _)| seq.wrapping_sub(ack) as i32 <= 0)
        {
            self.pending.pop_front();
        }
        self.body = state.into();
        for (_, frame) in &self.pending {
            movement::tick(
                world,
                &mut self.body,
                &MoveInput::from(*frame),
                &self.params,
            );
        }
        let after = self.body.pos;
        let error = [
            before[0] - after[0],
            before[1] - after[1],
            before[2] - after[2],
        ];
        if error.iter().any(|e| e.abs() > 1e-4) {
            // Start from where the player was drawn and blend to the corrected position.
            self.correction = error;
            self.correction_left = CORRECTION_TIME;
        }
    }

    /// Where to draw the local player's body, including any correction still being blended.
    pub fn render_position(&self) -> [f32; 3] {
        let k = (self.correction_left / CORRECTION_TIME).clamp(0.0, 1.0);
        [
            self.body.pos[0] + self.correction[0] * k,
            self.body.pos[1] + self.correction[1] * k,
            self.body.pos[2] + self.correction[2] * k,
        ]
    }

    /// Camera position for the local player.
    pub fn eye(&self) -> [f32; 3] {
        let base = self.body.eye(&self.params);
        let p = self.render_position();
        [p[0], p[1], base[2] - self.body.pos[2] + p[2]]
    }

    /// Advance real time (for blending, interpolation and keep-alives).
    pub fn advance(&mut self, dt: f32) {
        self.correction_left = (self.correction_left - dt).max(0.0);
        self.since_sent += dt;
        if self.since_sent >= 1.0 && self.id.is_some() && self.outbox.is_empty() {
            self.outbox.push(ClientMsg::KeepAlive);
        }
        if let Some(latest) = self.latest_tick {
            let latest = latest as f32;
            self.render_tick = (self.render_tick + dt / TICK)
                .clamp(latest - INTERP_DELAY_TICKS * 2.0, latest - 1.0);
        }
    }

    /// Other players, interpolated between server updates.
    pub fn remote_views(&self) -> Vec<RemoteView> {
        let t = self.render_tick;
        self.remotes
            .iter()
            .filter(|(_, r)| r.spawned)
            .filter_map(|(id, r)| {
                let snaps = &r.snapshots;
                let after = snaps.iter().position(|(tick, _)| *tick as f32 >= t);
                let (a, b) = match after {
                    Some(0) => (snaps.front()?, snaps.front()?),
                    Some(i) => (&snaps[i - 1], &snaps[i]),
                    None => (snaps.back()?, snaps.back()?),
                };
                let span = (b.0 as f32 - a.0 as f32).max(1.0);
                let k = ((t - a.0 as f32) / span).clamp(0.0, 1.0);
                let (pa, pb) = (a.1.position(), b.1.position());
                let lerp = |x: f32, y: f32| x + (y - x) * k;
                Some(RemoteView {
                    id: *id,
                    pos: [lerp(pa[0], pb[0]), lerp(pa[1], pb[1]), lerp(pa[2], pb[2])],
                    yaw: b.1.yaw(),
                    pitch: lerp(a.1.pitch(), b.1.pitch()),
                    crouched: b.1.flags & 1 != 0,
                })
            })
            .collect()
    }

    pub fn loading_done(&self) -> bool {
        self.end_of_stream
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use webspades_sim::block::Cell;
    use webspades_sim::map::MapMetadata;

    fn map() -> MapFile {
        let mut world = World::new(WorldSize::new(64, 64, 64)).unwrap();
        for x in 0..64 {
            for y in 0..64 {
                for z in 2..8 {
                    world.set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
                }
            }
        }
        world.compact();
        MapFile::from_world(&world, MapMetadata::default())
    }

    fn joined(file: &MapFile) -> Session {
        let mut s = Session::new("me");
        s.handle(ServerMsg::Welcome {
            player_id: 0,
            map: file.header.clone(),
        });
        s.map_status(None);
        for (pos, body) in &file.chunks {
            s.handle(ServerMsg::Chunk {
                pos: [pos.x as u16, pos.y as u16, pos.z as u16],
                body: body.clone(),
                original: true,
            });
        }
        s.handle(ServerMsg::EndOfStream);
        s.handle(ServerMsg::Spawned {
            id: 0,
            pos: [16.0, 16.0, 4.001],
        });
        s.take_outbox();
        s
    }

    #[test]
    fn streamed_map_is_cached_and_reloads() {
        let file = map();
        let mut s = joined(&file);
        let (hash, bytes) = s.take_map_to_cache().expect("map ready to cache");
        assert_eq!(hash, file.header.content_hash);

        let mut again = Session::new("me");
        again.handle(ServerMsg::Welcome {
            player_id: 0,
            map: file.header.clone(),
        });
        again.map_status(Some(&bytes));
        let out = again.take_outbox();
        assert!(out.contains(&ClientMsg::MapStatus { cached: Some(hash) }));
        assert!(again.world.unwrap().is_solid(BlockPos::new(3, 3, 5)));
    }

    #[test]
    fn damaged_cache_is_not_used() {
        let file = map();
        let mut s = Session::new("me");
        s.handle(ServerMsg::Welcome {
            player_id: 0,
            map: file.header.clone(),
        });
        s.map_status(Some(b"garbage"));
        assert!(
            s.take_outbox()
                .contains(&ClientMsg::MapStatus { cached: None })
        );
    }

    #[test]
    fn prediction_matches_server_means_no_jump() {
        let file = map();
        let mut client = joined(&file);
        let mut server_body = client.body;
        let world = client.world.clone().unwrap();
        let fwd = MoveInput {
            forward: true,
            ..Default::default()
        };
        for _ in 0..30 {
            client.fixed_tick(fwd);
        }
        // Server has processed the first 20 inputs.
        let wire = MoveInput::from(InputFrame::from(fwd));
        for _ in 0..20 {
            movement::tick(&world, &mut server_body, &wire, &MovementParams::AOS);
        }
        let before = client.render_position();
        client.handle(ServerMsg::OwnState {
            ack: 19,
            state: server_body.into(),
        });
        assert_eq!(client.render_position(), before);
        assert_eq!(client.correction_left, 0.0);
    }

    #[test]
    fn wrong_prediction_is_blended_within_100ms() {
        let file = map();
        let mut client = joined(&file);
        for _ in 0..10 {
            client.fixed_tick(MoveInput {
                forward: true,
                ..Default::default()
            });
        }
        let drawn = client.render_position();
        // The server says the player never moved (say a block was in the way).
        let mut server_body = PlayerBody::new([16.0, 16.0, 4.001]);
        server_body.grounded = true;
        client.handle(ServerMsg::OwnState {
            ack: 9,
            state: server_body.into(),
        });
        assert_eq!(client.render_position(), drawn, "no visible jump at first");
        client.advance(0.05);
        let mid = client.render_position();
        assert!(mid[0] < drawn[0] && mid[0] > server_body.pos[0]);
        client.advance(0.05);
        assert_eq!(client.render_position(), client.body.pos);
    }

    #[test]
    fn remote_players_are_interpolated() {
        let file = map();
        let mut s = joined(&file);
        s.handle(ServerMsg::PlayerJoined {
            id: 1,
            name: "other".into(),
        });
        let at = |x: f32| {
            let mut b = PlayerBody::new([x, 10.0, 4.0]);
            b.crouched = false;
            RemotePlayer::quantise(1, &b, 0.0, 0.0)
        };
        for (i, tick) in (100..=120).step_by(2).enumerate() {
            s.handle(ServerMsg::Players {
                tick,
                players: vec![at(10.0 + i as f32)],
            });
        }
        // Halfway between two updates the drawn position is halfway between them.
        s.render_tick = 105.0;
        let x = s.remote_views()[0].pos[0];
        assert!((x - 12.5).abs() < 0.01, "x = {x}");
    }

    #[test]
    fn inputs_carry_redundancy() {
        let file = map();
        let mut s = joined(&file);
        for _ in 0..5 {
            s.fixed_tick(MoveInput::default());
        }
        let out = s.take_outbox();
        match out.last() {
            Some(ClientMsg::Input { first_seq, frames }) => {
                assert_eq!(*first_seq, 2);
                assert_eq!(frames.len(), INPUT_REDUNDANCY);
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn rejected_session() {
        let mut s = Session::new("me");
        s.handle(ServerMsg::Reject(Reject::NameTaken));
        assert_eq!(s.phase, Phase::Rejected(Reject::NameTaken));
    }
}
