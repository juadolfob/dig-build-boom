//! WebSpades network messages and their encoding, shared by client and server.
//!
//! Every message is one transport frame: a message type byte followed by a postcard payload,
//! at most [`MAX_MESSAGE_SIZE`] bytes in total. The same bytes are used on every transport.

use serde::{Deserialize, Serialize, de::DeserializeOwned};
use webspades_sim::map::{CellCode, ChunkBody, ContentHash, MapHeader};
use webspades_sim::movement::{MoveInput, PlayerBody};
use webspades_sim::tools::{Tool, ToolInput, ToolState};

/// Bumped whenever messages change incompatibly.
pub const PROTOCOL_VERSION: u16 = 2;

/// Largest message either side accepts (1 MiB).
pub const MAX_MESSAGE_SIZE: usize = 1 << 20;

/// Longest player name, in characters.
pub const MAX_NAME_CHARS: usize = 20;

/// How many recent inputs each input message repeats.
pub const INPUT_REDUNDANCY: usize = 3;

/// Remote player positions are sent in units of 1/256 m.
pub const POSITION_SCALE: f32 = 256.0;

pub type PlayerId = u8;

/// Messages from client to server.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum ClientMsg {
    Hello {
        protocol: u16,
        name: String,
    },
    /// Reply to [`ServerMsg::Welcome`]: whether the client has this map cached.
    MapStatus {
        cached: Option<ContentHash>,
    },
    /// The newest inputs, newest last; the first frame's sequence number is `first_seq`.
    /// `view_tick` is the server tick the client was showing for other players (for lag
    /// compensation).
    Input {
        first_seq: u32,
        view_tick: u32,
        frames: Vec<InputFrame>,
    },
    KeepAlive,
    ChooseTeam {
        team: u8,
    },
    /// Weapon for the next life.
    ChooseWeapon {
        weapon: u8,
    },
    SetColour {
        rgb: u32,
    },
    /// Take the colour of the block the player is aiming at.
    PickColour,
}

/// Messages from server to client.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum ServerMsg {
    /// The map header carries size, water level, metadata (incl. fog colour) and content hash.
    Welcome {
        player_id: PlayerId,
        map: MapHeader,
    },
    Reject(Reject),
    PlayerJoined {
        id: PlayerId,
        name: String,
        team: u8,
    },
    PlayerLeft {
        id: PlayerId,
    },
    /// One world chunk. `original` chunks are the map as loaded (clients cache those); others
    /// carry the chunk's current contents after changes.
    Chunk {
        pos: [u16; 3],
        body: ChunkBody,
        original: bool,
    },
    /// All chunks the client needs have been sent; unsent chunks are air.
    EndOfStream,
    Spawned {
        id: PlayerId,
        pos: [f32; 3],
        team: u8,
        weapon: u8,
    },
    /// The receiving player's authoritative state after processing input `ack`.
    OwnState {
        ack: u32,
        state: BodyState,
        tools: ToolState,
        health: u8,
    },
    /// Other players, quantised.
    Players {
        tick: u32,
        players: Vec<RemotePlayer>,
    },
    BlockChange {
        pos: [u16; 3],
        cell: CellCode,
    },
    FogColour {
        rgb: u32,
    },
    KeepAlive,
    TeamChanged {
        id: PlayerId,
        team: u8,
    },
    Killed {
        killer: Option<PlayerId>,
        victim: PlayerId,
        cause: KillCause,
    },
    /// Sent to the player who took damage.
    Damaged {
        amount: u8,
        health: u8,
        /// Where the damage came from, if anywhere.
        from: Option<[f32; 3]>,
    },
    /// Another player fired: one direction per pellet.
    Shot {
        shooter: PlayerId,
        origin: [f32; 3],
        directions: Vec<[f32; 3]>,
    },
    BlockDamage {
        pos: [u16; 3],
        damage: u8,
    },
    HeldTool {
        id: PlayerId,
        tool: u8,
        colour: u32,
    },
}

/// Why a player died.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum KillCause {
    Weapon(u8),
    Headshot(u8),
    Spade,
    Fall,
    TeamChange,
}

/// Why the server refused a hello.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum Reject {
    VersionMismatch { expected: u16 },
    InvalidName,
    NameTaken,
    ServerFull,
}

impl core::fmt::Display for Reject {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            Reject::VersionMismatch { expected } => {
                write!(
                    f,
                    "version mismatch: the server expects protocol version {expected}"
                )
            }
            Reject::InvalidName => f.write_str("that name is not allowed"),
            Reject::NameTaken => f.write_str("that name is taken"),
            Reject::ServerFull => f.write_str("server full"),
        }
    }
}

/// One tick of input on the wire.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct InputFrame {
    pub keys: u16,
    pub tool: u8,
    pub yaw: f32,
    pub pitch: f32,
}

impl InputFrame {
    const FORWARD: u16 = 1;
    const BACK: u16 = 1 << 1;
    const LEFT: u16 = 1 << 2;
    const RIGHT: u16 = 1 << 3;
    const JUMP: u16 = 1 << 4;
    const CROUCH: u16 = 1 << 5;
    const SPRINT: u16 = 1 << 6;
    const SNEAK: u16 = 1 << 7;
    const AIM: u16 = 1 << 8;
    const PRIMARY: u16 = 1 << 9;
    const SECONDARY: u16 = 1 << 10;
    const RELOAD: u16 = 1 << 11;
    const FINE: u16 = 1 << 12;

    /// Movement plus tool input for one tick.
    pub fn new(movement: MoveInput, tools: ToolInput) -> Self {
        let bit = |on: bool, b: u16| if on { b } else { 0 };
        let mut f = Self::from(movement);
        f.keys |= bit(tools.primary, Self::PRIMARY)
            | bit(tools.secondary, Self::SECONDARY)
            | bit(tools.reload, Self::RELOAD)
            | bit(tools.fine, Self::FINE);
        f.tool = tools.tool.to_u8();
        f
    }

    /// The tool part of this input.
    pub fn tools(&self) -> ToolInput {
        let on = |b: u16| self.keys & b != 0;
        ToolInput {
            tool: Tool::from_u8(self.tool),
            primary: on(Self::PRIMARY),
            secondary: on(Self::SECONDARY),
            reload: on(Self::RELOAD),
            fine: on(Self::FINE),
            crouch: on(Self::CROUCH),
        }
    }
}

impl From<MoveInput> for InputFrame {
    fn from(i: MoveInput) -> Self {
        let bit = |on: bool, b: u16| if on { b } else { 0 };
        Self {
            keys: bit(i.forward, Self::FORWARD)
                | bit(i.back, Self::BACK)
                | bit(i.left, Self::LEFT)
                | bit(i.right, Self::RIGHT)
                | bit(i.jump, Self::JUMP)
                | bit(i.crouch, Self::CROUCH)
                | bit(i.sprint, Self::SPRINT)
                | bit(i.sneak, Self::SNEAK)
                | bit(i.aim, Self::AIM),
            tool: Tool::Gun.to_u8(),
            yaw: i.yaw,
            pitch: i.pitch,
        }
    }
}

impl From<InputFrame> for MoveInput {
    fn from(f: InputFrame) -> Self {
        let on = |b: u16| f.keys & b != 0;
        let finite = |v: f32| if v.is_finite() { v } else { 0.0 };
        Self {
            forward: on(InputFrame::FORWARD),
            back: on(InputFrame::BACK),
            left: on(InputFrame::LEFT),
            right: on(InputFrame::RIGHT),
            jump: on(InputFrame::JUMP),
            crouch: on(InputFrame::CROUCH),
            sprint: on(InputFrame::SPRINT),
            sneak: on(InputFrame::SNEAK),
            aim: on(InputFrame::AIM),
            yaw: finite(f.yaw),
            pitch: finite(f.pitch)
                .clamp(-core::f32::consts::FRAC_PI_2, core::f32::consts::FRAC_PI_2),
        }
    }
}

/// Exact player state, so client replay matches the server bit for bit.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct BodyState {
    pub pos: [f32; 3],
    pub vel: [f32; 3],
    pub flags: u8,
    pub ease_offset: f32,
    pub ease_time: f32,
}

impl From<PlayerBody> for BodyState {
    fn from(b: PlayerBody) -> Self {
        Self {
            pos: b.pos,
            vel: b.vel,
            flags: b.crouched as u8 | (b.grounded as u8) << 1,
            ease_offset: b.ease_offset,
            ease_time: b.ease_time,
        }
    }
}

impl From<BodyState> for PlayerBody {
    fn from(s: BodyState) -> Self {
        Self {
            pos: s.pos,
            vel: s.vel,
            crouched: s.flags & 1 != 0,
            grounded: s.flags & 2 != 0,
            ease_offset: s.ease_offset,
            ease_time: s.ease_time,
        }
    }
}

/// Another player's state, quantised for bandwidth.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemotePlayer {
    pub id: PlayerId,
    /// Bottom center of the box in 1/256 m.
    pub pos: [i32; 3],
    /// Full turn = 65536.
    pub yaw: u16,
    /// −90°..90° mapped to 0..65535.
    pub pitch: u16,
    /// Bit 0: crouched.
    pub flags: u8,
    pub tool: u8,
}

impl RemotePlayer {
    pub fn quantise(id: PlayerId, body: &PlayerBody, yaw: f32, pitch: f32, tool: u8) -> Self {
        use core::f32::consts::{PI, TAU};
        let q = |v: f32| (v * POSITION_SCALE).round() as i32;
        let turn = yaw.rem_euclid(TAU) / TAU;
        Self {
            id,
            pos: [q(body.pos[0]), q(body.pos[1]), q(body.pos[2])],
            yaw: (turn * 65536.0) as u32 as u16,
            pitch: (((pitch / PI) + 0.5).clamp(0.0, 1.0) * 65535.0).round() as u16,
            flags: body.crouched as u8,
            tool,
        }
    }

    pub fn position(&self) -> [f32; 3] {
        self.pos.map(|v| v as f32 / POSITION_SCALE)
    }

    pub fn yaw(&self) -> f32 {
        self.yaw as f32 / 65536.0 * core::f32::consts::TAU
    }

    pub fn pitch(&self) -> f32 {
        (self.pitch as f32 / 65535.0 - 0.5) * core::f32::consts::PI
    }
}

/// Why a frame could not be decoded. Any of these closes the connection with a protocol error.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DecodeError {
    Empty,
    TooLarge(usize),
    UnknownType(u8),
    Malformed(u8),
}

impl core::fmt::Display for DecodeError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            DecodeError::Empty => f.write_str("empty message"),
            DecodeError::TooLarge(n) => {
                write!(
                    f,
                    "message of {n} bytes exceeds the {MAX_MESSAGE_SIZE}-byte limit"
                )
            }
            DecodeError::UnknownType(t) => write!(f, "unknown message type {t}"),
            DecodeError::Malformed(t) => write!(f, "malformed message of type {t}"),
        }
    }
}

impl std::error::Error for DecodeError {}

/// A message direction with stable type identifiers.
pub trait Message: Serialize + DeserializeOwned + Sized {
    fn type_id(&self) -> u8;
    /// Whether a type identifier exists in this direction.
    fn known_type(id: u8) -> bool;
}

impl Message for ClientMsg {
    fn type_id(&self) -> u8 {
        match self {
            ClientMsg::Hello { .. } => 0,
            ClientMsg::MapStatus { .. } => 1,
            ClientMsg::Input { .. } => 2,
            ClientMsg::KeepAlive => 3,
            ClientMsg::ChooseTeam { .. } => 4,
            ClientMsg::ChooseWeapon { .. } => 5,
            ClientMsg::SetColour { .. } => 6,
            ClientMsg::PickColour => 7,
        }
    }

    fn known_type(id: u8) -> bool {
        id <= 7
    }
}

impl Message for ServerMsg {
    fn type_id(&self) -> u8 {
        match self {
            ServerMsg::Welcome { .. } => 0,
            ServerMsg::Reject(_) => 1,
            ServerMsg::PlayerJoined { .. } => 2,
            ServerMsg::PlayerLeft { .. } => 3,
            ServerMsg::Chunk { .. } => 4,
            ServerMsg::EndOfStream => 5,
            ServerMsg::Spawned { .. } => 6,
            ServerMsg::OwnState { .. } => 7,
            ServerMsg::Players { .. } => 8,
            ServerMsg::BlockChange { .. } => 9,
            ServerMsg::FogColour { .. } => 10,
            ServerMsg::KeepAlive => 11,
            ServerMsg::TeamChanged { .. } => 12,
            ServerMsg::Killed { .. } => 13,
            ServerMsg::Damaged { .. } => 14,
            ServerMsg::Shot { .. } => 15,
            ServerMsg::BlockDamage { .. } => 16,
            ServerMsg::HeldTool { .. } => 17,
        }
    }

    fn known_type(id: u8) -> bool {
        id <= 17
    }
}

/// Encode a message as one frame. The postcard payload is the enum itself, so its variant index
/// must match [`Message::type_id`] (checked in tests); the leading byte lets receivers reject
/// unknown types before parsing.
pub fn encode<M: Message>(msg: &M) -> Vec<u8> {
    let mut out = vec![msg.type_id()];
    postcard::to_io(msg, &mut out).expect("encoding to memory cannot fail");
    debug_assert!(out.len() <= MAX_MESSAGE_SIZE, "message too large to send");
    out
}

pub fn decode<M: Message>(frame: &[u8]) -> Result<M, DecodeError> {
    if frame.len() > MAX_MESSAGE_SIZE {
        return Err(DecodeError::TooLarge(frame.len()));
    }
    let (&id, payload) = frame.split_first().ok_or(DecodeError::Empty)?;
    if !M::known_type(id) {
        return Err(DecodeError::UnknownType(id));
    }
    let msg: M = postcard::from_bytes(payload).map_err(|_| DecodeError::Malformed(id))?;
    if msg.type_id() != id {
        return Err(DecodeError::Malformed(id));
    }
    Ok(msg)
}

/// Normalise and check a player name: whitespace trimmed, 1–20 characters, no control
/// characters. Uniqueness is checked by the server.
pub fn validate_name(raw: &str) -> Option<String> {
    let name = raw.trim();
    let chars = name.chars().count();
    ((1..=MAX_NAME_CHARS).contains(&chars) && !name.chars().any(char::is_control))
        .then(|| name.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    fn all_server_msgs() -> Vec<ServerMsg> {
        vec![
            ServerMsg::Welcome {
                player_id: 3,
                map: MapHeader {
                    size: [1024, 1024, 160],
                    water_level: Some(7),
                    metadata: Default::default(),
                    content_hash: ContentHash([7; 32]),
                },
            },
            ServerMsg::Reject(Reject::VersionMismatch { expected: 4 }),
            ServerMsg::PlayerJoined {
                id: 1,
                name: "Deuce".into(),
                team: 1,
            },
            ServerMsg::PlayerLeft { id: 1 },
            ServerMsg::Chunk {
                pos: [1, 2, 3],
                body: ChunkBody::Compressed(vec![1, 2, 3]),
                original: true,
            },
            ServerMsg::EndOfStream,
            ServerMsg::Spawned {
                id: 1,
                pos: [1.0, 2.0, 3.0],
                team: 0,
                weapon: 2,
            },
            ServerMsg::OwnState {
                ack: 99,
                state: PlayerBody::new([1.5, 2.5, 3.5]).into(),
                tools: ToolState::new(webspades_sim::tools::Weapon::Smg, 0x123456),
                health: 73,
            },
            ServerMsg::Players {
                tick: 5,
                players: vec![RemotePlayer::quantise(
                    2,
                    &PlayerBody::new([10.0, 20.0, 30.0]),
                    1.0,
                    0.5,
                    1,
                )],
            },
            ServerMsg::BlockChange {
                pos: [5, 6, 7],
                cell: CellCode::Solid(1, 2, 3),
            },
            ServerMsg::FogColour { rgb: 0x330000 },
            ServerMsg::KeepAlive,
            ServerMsg::TeamChanged { id: 4, team: 1 },
            ServerMsg::Killed {
                killer: Some(2),
                victim: 4,
                cause: KillCause::Headshot(0),
            },
            ServerMsg::Damaged {
                amount: 49,
                health: 51,
                from: Some([1.0, 2.0, 3.0]),
            },
            ServerMsg::Shot {
                shooter: 2,
                origin: [1.0, 2.0, 3.0],
                directions: vec![[1.0, 0.0, 0.0]; 8],
            },
            ServerMsg::BlockDamage {
                pos: [1, 2, 3],
                damage: 50,
            },
            ServerMsg::HeldTool {
                id: 2,
                tool: 1,
                colour: 0xFF0000,
            },
        ]
    }

    fn all_client_msgs() -> Vec<ClientMsg> {
        vec![
            ClientMsg::Hello {
                protocol: PROTOCOL_VERSION,
                name: "Deuce".into(),
            },
            ClientMsg::MapStatus {
                cached: Some(ContentHash([1; 32])),
            },
            ClientMsg::Input {
                first_seq: 10,
                view_tick: 1234,
                frames: vec![InputFrame::default(); INPUT_REDUNDANCY],
            },
            ClientMsg::KeepAlive,
            ClientMsg::ChooseTeam { team: 1 },
            ClientMsg::ChooseWeapon { weapon: 2 },
            ClientMsg::SetColour { rgb: 0x00FF00 },
            ClientMsg::PickColour,
        ]
    }

    #[test]
    fn round_trip_and_type_ids_match_variant_order() {
        for (i, msg) in all_server_msgs().into_iter().enumerate() {
            let frame = encode(&msg);
            assert_eq!(frame[0] as usize, i);
            assert_eq!(frame[1] as usize, i, "postcard variant index");
            assert_eq!(decode::<ServerMsg>(&frame).unwrap(), msg);
        }
        for (i, msg) in all_client_msgs().into_iter().enumerate() {
            let frame = encode(&msg);
            assert_eq!(frame[0] as usize, i);
            assert_eq!(decode::<ClientMsg>(&frame).unwrap(), msg);
        }
    }

    #[test]
    fn oversized_message() {
        let frame = vec![0u8; MAX_MESSAGE_SIZE + 1];
        assert_eq!(
            decode::<ClientMsg>(&frame),
            Err(DecodeError::TooLarge(MAX_MESSAGE_SIZE + 1))
        );
    }

    #[test]
    fn unknown_message_type() {
        assert_eq!(
            decode::<ClientMsg>(&[200, 0]),
            Err(DecodeError::UnknownType(200))
        );
        assert_eq!(
            decode::<ServerMsg>(&[18]),
            Err(DecodeError::UnknownType(18))
        );
        assert_eq!(decode::<ServerMsg>(&[]), Err(DecodeError::Empty));
    }

    #[test]
    fn mismatched_type_byte_is_malformed() {
        let mut frame = encode(&ClientMsg::KeepAlive);
        frame[0] = 0;
        assert_eq!(decode::<ClientMsg>(&frame), Err(DecodeError::Malformed(0)));
    }

    #[test]
    fn version_mismatch_rejection_names_expected_version() {
        let reject = Reject::VersionMismatch { expected: 4 };
        assert!(reject.to_string().contains('4'));
    }

    #[test]
    fn player_names() {
        assert_eq!(validate_name("  Deuce  ").as_deref(), Some("Deuce"));
        assert_eq!(validate_name("ÄÖÜ漢字").as_deref(), Some("ÄÖÜ漢字"));
        assert_eq!(validate_name(&"x".repeat(20)).map(|n| n.len()), Some(20));
        assert_eq!(validate_name(&"x".repeat(21)), None);
        assert_eq!(validate_name("   "), None);
        assert_eq!(validate_name("bad\u{7}name"), None);
    }

    #[test]
    fn input_frame_round_trip() {
        let input = MoveInput {
            forward: true,
            jump: true,
            aim: true,
            yaw: 1.25,
            pitch: -0.5,
            ..Default::default()
        };
        assert_eq!(MoveInput::from(InputFrame::from(input)), input);
        let hostile = InputFrame {
            keys: u16::MAX,
            tool: 200,
            yaw: f32::NAN,
            pitch: 100.0,
        };
        let m = MoveInput::from(hostile);
        assert_eq!(m.yaw, 0.0);
        assert_eq!(m.pitch, core::f32::consts::FRAC_PI_2);
    }

    #[test]
    fn input_frame_carries_tool_input() {
        use webspades_sim::tools::Tool;
        let tools = ToolInput {
            tool: Tool::Block,
            primary: true,
            fine: true,
            crouch: true,
            ..Default::default()
        };
        let movement = MoveInput {
            crouch: true,
            ..Default::default()
        };
        let frame = InputFrame::new(movement, tools);
        assert_eq!(frame.tools(), tools);
        assert_eq!(MoveInput::from(frame), movement);
    }

    #[test]
    fn body_state_is_exact() {
        let mut body = PlayerBody::new([1.1, 2.2, 3.3]);
        body.vel = [0.1, -0.2, 0.3];
        body.crouched = true;
        body.ease_offset = -0.7;
        body.ease_time = 0.1;
        assert_eq!(PlayerBody::from(BodyState::from(body)), body);
    }

    #[test]
    fn remote_quantisation_is_close() {
        let body = PlayerBody::new([123.456, 78.9, 40.25]);
        let q = RemotePlayer::quantise(1, &body, -0.5, 0.3, 0);
        for (a, b) in q.position().iter().zip(body.pos) {
            assert!((a - b).abs() <= 0.5 / POSITION_SCALE);
        }
        assert!((q.yaw() - (core::f32::consts::TAU - 0.5)).abs() < 1e-3);
        assert!((q.pitch() - 0.3).abs() < 1e-3);
    }
}
