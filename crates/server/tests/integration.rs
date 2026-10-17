//! End-to-end tests: real WebSocket and WebTransport clients against a running server.

use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use tokio::net::TcpStream;
use tokio::time::{Instant, timeout};
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};
use webspades_proto::{self as proto, ClientMsg, InputFrame, PROTOCOL_VERSION, ServerMsg};
use webspades_server::game::{Game, GameConfig};
use webspades_server::net::{Event, NetConfig, ServerHandle, start};
use webspades_sim::block::Cell;
use webspades_sim::map::{MapFile, MapMetadata, decode_chunk};
use webspades_sim::movement::MoveInput;
use webspades_sim::{BlockPos, ChunkPos, Rgb, World, WorldSize};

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

async fn server(webtransport_port: Option<u16>) -> ServerHandle {
    let game = Game::new(test_map(), GameConfig::default()).unwrap();
    start(
        game,
        NetConfig {
            ws_addr: "127.0.0.1:0".parse().unwrap(),
            tls: None,
            webtransport_port,
            public_host: "localhost".into(),
        },
    )
    .await
    .unwrap()
}

type Ws = WebSocketStream<MaybeTlsStream<TcpStream>>;

/// A headless client that keeps its own copy of the world.
struct TestClient {
    ws: Ws,
    world: Option<World>,
    id: Option<u8>,
    spawned: bool,
    end_of_stream: bool,
    others_updates: usize,
    last_ack: Option<u32>,
    last_pos: Option<[f32; 3]>,
    /// Latest known position of other players, and the newest player-update tick.
    others: std::collections::BTreeMap<u8, [f32; 3]>,
    latest_tick: u32,
    killed: Vec<(Option<u8>, u8)>,
    spawns: Vec<u8>,
}

impl TestClient {
    async fn connect(handle: &ServerHandle) -> Self {
        let url = format!("ws://{}", handle.ws_addr);
        let (ws, _) = tokio_tungstenite::connect_async(url).await.unwrap();
        Self {
            ws,
            world: None,
            id: None,
            spawned: false,
            end_of_stream: false,
            others_updates: 0,
            last_ack: None,
            last_pos: None,
            others: Default::default(),
            latest_tick: 0,
            killed: Vec::new(),
            spawns: Vec::new(),
        }
    }

    async fn send(&mut self, msg: &ClientMsg) {
        self.ws
            .send(Message::Binary(proto::encode(msg).into()))
            .await
            .unwrap();
    }

    async fn join(handle: &ServerHandle, name: &str) -> Self {
        let mut c = Self::connect(handle).await;
        c.send(&ClientMsg::Hello {
            protocol: PROTOCOL_VERSION,
            name: name.into(),
        })
        .await;
        c.send(&ClientMsg::MapStatus { cached: None }).await;
        c.pump_until(Duration::from_secs(10), |c| c.spawned).await;
        c
    }

    fn handle(&mut self, msg: ServerMsg) {
        match msg {
            ServerMsg::Welcome { player_id, map } => {
                self.id = Some(player_id);
                let [x, y, z] = map.size;
                let mut w = World::new(WorldSize::new(x, y, z)).unwrap();
                w.set_water_level(map.water_level).unwrap();
                self.world = Some(w);
            }
            ServerMsg::Chunk { pos, body, .. } => {
                let pos = ChunkPos::new(pos[0] as i32, pos[1] as i32, pos[2] as i32);
                let chunk = decode_chunk(&body).unwrap();
                self.world.as_mut().unwrap().set_chunk_raw(pos, chunk);
            }
            ServerMsg::BlockChange { pos, cell } => {
                let pos = BlockPos::new(pos[0] as i32, pos[1] as i32, pos[2] as i32);
                self.world.as_mut().unwrap().set_cell_raw(pos, cell.into());
            }
            ServerMsg::EndOfStream => self.end_of_stream = true,
            ServerMsg::Spawned { id, pos, .. } => {
                self.spawns.push(id);
                if Some(id) == self.id {
                    self.spawned = true;
                    self.last_pos = Some(pos);
                } else {
                    self.others.insert(id, pos);
                }
            }
            ServerMsg::Killed { killer, victim, .. } => self.killed.push((killer, victim)),
            ServerMsg::Players { players, tick } => {
                self.latest_tick = self.latest_tick.max(tick);
                if !players.is_empty() {
                    self.others_updates += 1;
                }
                for p in players {
                    self.others.insert(p.id, p.position());
                }
            }
            ServerMsg::OwnState { ack, state, .. } => {
                self.last_ack = Some(ack);
                self.last_pos = Some(state.pos);
            }
            _ => {}
        }
    }

    /// Process messages until `done` or the time runs out. Returns the close frame if closed.
    async fn pump_until(
        &mut self,
        limit: Duration,
        done: impl Fn(&Self) -> bool,
    ) -> Option<Option<CloseCode>> {
        let deadline = Instant::now() + limit;
        while !done(self) {
            let left = deadline.saturating_duration_since(Instant::now());
            match timeout(left, self.ws.next()).await {
                Err(_) => panic!("timed out waiting"),
                Ok(Some(Ok(Message::Binary(b)))) => self.handle(proto::decode(&b).unwrap()),
                Ok(Some(Ok(Message::Close(frame)))) => return Some(frame.map(|f| f.code)),
                Ok(None) => return Some(None),
                Ok(_) => {}
            }
        }
        None
    }

    async fn pump_for(&mut self, d: Duration) {
        let deadline = Instant::now() + d;
        while let Ok(Some(Ok(m))) = timeout(
            deadline.saturating_duration_since(Instant::now()),
            self.ws.next(),
        )
        .await
        {
            if let Message::Binary(b) = m {
                self.handle(proto::decode(&b).unwrap());
            }
        }
    }
}

#[tokio::test]
async fn text_frame_closes_with_protocol_error() {
    let handle = server(None).await;
    let mut c = TestClient::connect(&handle).await;
    c.ws.send(Message::Text("hello".into())).await.unwrap();
    let closed = c.pump_until(Duration::from_secs(5), |_| false).await;
    assert_eq!(closed, Some(Some(CloseCode::Protocol)));
}

#[tokio::test]
async fn message_before_hello_closes() {
    let handle = server(None).await;
    let mut c = TestClient::connect(&handle).await;
    c.send(&ClientMsg::KeepAlive).await;
    let closed = c.pump_until(Duration::from_secs(5), |_| false).await;
    assert_eq!(closed, Some(Some(CloseCode::Protocol)));
}

#[tokio::test]
async fn players_see_each_other_and_move() {
    let handle = server(None).await;
    let mut a = TestClient::join(&handle, "Alpha").await;
    let mut b = TestClient::join(&handle, "Bravo").await;

    // Alpha walks forward for one second, one input per tick.
    let start = a.last_pos;
    let fwd = InputFrame::from(MoveInput {
        forward: true,
        ..Default::default()
    });
    let started = Instant::now();
    let mut seq = 0u32;
    let mut interval = tokio::time::interval(Duration::from_secs(1) / 60);
    while started.elapsed() < Duration::from_secs(1) {
        interval.tick().await;
        let first = seq.saturating_sub(2);
        a.send(&ClientMsg::Input {
            first_seq: first,
            view_tick: 0,
            frames: vec![fwd; (seq - first + 1) as usize],
        })
        .await;
        seq += 1;
    }
    a.pump_for(Duration::from_millis(300)).await;
    b.pump_for(Duration::from_secs(1)).await;

    assert_eq!(a.last_ack, Some(seq - 1));
    let (from, to) = (start.unwrap(), a.last_pos.unwrap());
    assert!(to[0] - from[0] > 3.0, "moved {from:?} → {to:?}");
    // Bravo saw Alpha at least 20 times in one second.
    assert!(b.others_updates >= 20, "{} updates", b.others_updates);
}

#[tokio::test]
async fn block_changes_keep_worlds_identical() {
    let handle = server(None).await;
    let mut a = TestClient::join(&handle, "Alpha").await;

    // A second client starts streaming; changes happen meanwhile, including place-then-remove.
    let mut b = TestClient::connect(&handle).await;
    b.send(&ClientMsg::Hello {
        protocol: PROTOCOL_VERSION,
        name: "Bravo".into(),
    })
    .await;
    b.send(&ClientMsg::MapStatus { cached: None }).await;
    let near = BlockPos::new(128, 128, 20);
    let far = BlockPos::new(2, 2, 10);
    let events = &handle.events;
    events
        .send(Event::EditBlock(near, Some(Rgb::new(200, 0, 0))))
        .unwrap();
    events
        .send(Event::EditBlock(far, Some(Rgb::new(0, 200, 0))))
        .unwrap();
    events.send(Event::EditBlock(far, None)).unwrap();
    events
        .send(Event::EditBlock(BlockPos::new(3, 3, 7), None))
        .unwrap();

    b.pump_until(Duration::from_secs(10), |c| c.end_of_stream)
        .await;
    a.pump_for(Duration::from_millis(200)).await;
    b.pump_for(Duration::from_millis(200)).await;

    for c in [&a, &b] {
        let w = c.world.as_ref().unwrap();
        assert_eq!(w.cell(near), Cell::Solid(Some(Rgb::new(200, 0, 0))));
        assert_eq!(w.cell(far), Cell::Air);
        assert_eq!(w.cell(BlockPos::new(3, 3, 7)), Cell::Air);
    }
    // Full comparison of the late joiner's world with the first client's.
    let (wa, wb) = (a.world.as_ref().unwrap(), b.world.as_ref().unwrap());
    for ((pa, ca), (_, cb)) in wa.chunks().zip(wb.chunks()) {
        assert!(ca.cells().eq(cb.cells()), "chunk {pa:?} differs");
    }
}

#[tokio::test]
async fn webtransport_and_websocket_play_together() {
    let handle = server(Some(43_888)).await;
    let hash = handle
        .cert_hash
        .lock()
        .unwrap()
        .clone()
        .expect("fingerprint published");
    let digest: [u8; 32] = (0..32)
        .map(|i| u8::from_str_radix(&hash[i * 2..i * 2 + 2], 16).unwrap())
        .collect::<Vec<_>>()
        .try_into()
        .unwrap();

    let mut ws = TestClient::join(&handle, "WebSocket").await;

    // WebTransport client trusting only the published fingerprint.
    let config = wtransport::ClientConfig::builder()
        .with_bind_default()
        .with_server_certificate_hashes([wtransport::tls::Sha256Digest::new(digest)])
        .build();
    let endpoint = wtransport::Endpoint::client(config).unwrap();
    let conn = endpoint
        .connect("https://localhost:43888")
        .await
        .expect("WebTransport connect with certificate fingerprint");
    let (mut send, mut recv) = conn.open_bi().await.unwrap().await.unwrap();
    let write = |msg: ClientMsg| {
        let bytes = proto::encode(&msg);
        let mut framed = (bytes.len() as u32).to_le_bytes().to_vec();
        framed.extend(bytes);
        framed
    };
    send.write_all(&write(ClientMsg::Hello {
        protocol: PROTOCOL_VERSION,
        name: "WebTransport".into(),
    }))
    .await
    .unwrap();
    send.write_all(&write(ClientMsg::MapStatus { cached: None }))
        .await
        .unwrap();

    let mut spawned = false;
    let mut sees_ws_player = false;
    let deadline = Instant::now() + Duration::from_secs(10);
    while !(spawned && sees_ws_player) && Instant::now() < deadline {
        let mut len = [0u8; 4];
        recv.read_exact(&mut len).await.unwrap();
        let mut buf = vec![0u8; u32::from_le_bytes(len) as usize];
        recv.read_exact(&mut buf).await.unwrap();
        match proto::decode::<ServerMsg>(&buf).unwrap() {
            ServerMsg::Spawned { id, .. } if Some(id) != ws.id => spawned = true,
            ServerMsg::Players { players, .. } => {
                sees_ws_player |= players.iter().any(|p| Some(p.id) == ws.id);
            }
            _ => {}
        }
    }
    assert!(spawned && sees_ws_player);
    ws.pump_for(Duration::from_millis(300)).await;
    assert!(
        ws.others_updates > 0,
        "WebSocket player sees the WebTransport player"
    );
}

#[tokio::test]
async fn shooting_an_enemy_to_death_and_respawning() {
    use webspades_sim::tools::{Tool, ToolInput};

    let handle = server(None).await;
    let mut a = TestClient::join(&handle, "Shooter").await;
    let mut b = TestClient::join(&handle, "Target").await;
    let (a_id, b_id) = (a.id.unwrap(), b.id.unwrap());
    a.pump_for(Duration::from_millis(300)).await;
    assert!(
        a.others.contains_key(&b_id),
        "shooter knows where the target is"
    );

    // Spawn protection lasts 2 s; then fire at the target's head until it dies.
    tokio::time::sleep(Duration::from_millis(2100)).await;
    let mut seq = 0u32;
    let mut interval = tokio::time::interval(Duration::from_secs(1) / 60);
    let deadline = Instant::now() + Duration::from_secs(15);
    while !a.killed.contains(&(Some(a_id), b_id)) {
        assert!(Instant::now() < deadline, "target never died");
        interval.tick().await;
        let eye = {
            let p = a.last_pos.unwrap();
            [p[0], p[1], p[2] + 2.25]
        };
        let t = a.others[&b_id];
        let aim = [t[0], t[1], t[2] + 2.3];
        let d = [aim[0] - eye[0], aim[1] - eye[1], aim[2] - eye[2]];
        let movement = MoveInput {
            yaw: d[1].atan2(d[0]),
            pitch: d[2].atan2((d[0] * d[0] + d[1] * d[1]).sqrt()),
            ..Default::default()
        };
        let tools = ToolInput {
            tool: Tool::Gun,
            primary: true,
            ..Default::default()
        };
        a.send(&ClientMsg::Input {
            first_seq: seq,
            view_tick: a.latest_tick,
            frames: vec![InputFrame::new(movement, tools)],
        })
        .await;
        seq += 1;
        // Keep both connections drained and alive.
        a.pump_for(Duration::from_millis(1)).await;
        b.pump_for(Duration::from_millis(1)).await;
        if seq.is_multiple_of(60) {
            b.send(&ClientMsg::KeepAlive).await;
        }
    }

    // The target respawns 5 s later.
    let died = Instant::now();
    let spawns_before = b.spawns.iter().filter(|id| **id == b_id).count();
    while b.spawns.iter().filter(|id| **id == b_id).count() == spawns_before {
        assert!(died.elapsed() < Duration::from_secs(7), "no respawn");
        b.send(&ClientMsg::KeepAlive).await;
        a.send(&ClientMsg::KeepAlive).await;
        b.pump_for(Duration::from_millis(100)).await;
        a.pump_for(Duration::from_millis(1)).await;
    }
    let waited = died.elapsed();
    assert!(
        waited >= Duration::from_millis(4500) && waited <= Duration::from_millis(6000),
        "respawned after {waited:?}"
    );
}
