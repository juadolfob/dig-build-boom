//! The `.wsmap` map file format.
//!
//! ```text
//! magic "WSMAP\0" | u16 LE format version | u32 LE header length | header (postcard)
//! u32 LE table length | chunk table (postcard) | chunk data (zstd frames, one per dense chunk)
//! ```
//!
//! The content hash is BLAKE3 over a canonical *uncompressed* encoding of the world and metadata,
//! so recompressing a map never changes its hash. It is checked on every load and doubles as the
//! cache key clients use for maps.

use std::io::Read;

use serde::{Deserialize, Serialize};

use crate::block::{Cell, Rgb};
use crate::chunk::{Chunk, DenseChunk};
use crate::coords::{CHUNK_VOLUME, ChunkPos};
use crate::world::{World, WorldError, WorldSize};

/// Identifier at the start of every `.wsmap` file.
pub const MAGIC: &[u8; 6] = b"WSMAP\0";

/// Newest format version this code reads and the one it writes.
pub const FORMAT_VERSION: u16 = 1;

/// AoS's default sky and fog colour.
pub const DEFAULT_FOG: Rgb = Rgb::from_hex(0x80E8FF);

/// A BLAKE3 content hash identifying a map.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ContentHash(pub [u8; 32]);

impl ContentHash {
    pub fn to_hex(&self) -> String {
        self.0.iter().map(|b| format!("{b:02x}")).collect()
    }
}

impl core::fmt::Debug for ContentHash {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        write!(f, "ContentHash({})", self.to_hex())
    }
}

/// An axis-aligned box in meters.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Area {
    pub min: [f32; 3],
    pub max: [f32; 3],
}

/// Where one team may spawn.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TeamSpawn {
    pub team: u8,
    pub areas: Vec<Area>,
}

/// Descriptive and gameplay information stored with a map.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MapMetadata {
    pub name: String,
    pub author: String,
    pub description: String,
    pub fog_colour: u32,
    pub spawns: Vec<TeamSpawn>,
}

impl Default for MapMetadata {
    fn default() -> Self {
        Self {
            name: String::new(),
            author: String::new(),
            description: String::new(),
            fog_colour: DEFAULT_FOG.to_hex(),
            spawns: Vec::new(),
        }
    }
}

/// Everything in the file header.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MapHeader {
    pub size: [u32; 3],
    pub water_level: Option<i32>,
    pub metadata: MapMetadata,
    pub content_hash: ContentHash,
}

/// How a chunk is stored in the file or sent over the network.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum ChunkBody {
    /// Every block is this cell. Stored inline.
    Uniform(CellCode),
    /// A zstd frame containing the canonical dense encoding.
    Compressed(Vec<u8>),
}

/// A cell in a compact serialisable form.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CellCode {
    Air,
    Water,
    Dirt,
    Solid(u8, u8, u8),
}

impl From<Cell> for CellCode {
    fn from(cell: Cell) -> Self {
        match cell {
            Cell::Air => CellCode::Air,
            Cell::Water => CellCode::Water,
            Cell::Solid(None) => CellCode::Dirt,
            Cell::Solid(Some(c)) => CellCode::Solid(c.r, c.g, c.b),
        }
    }
}

impl From<CellCode> for Cell {
    fn from(code: CellCode) -> Self {
        match code {
            CellCode::Air => Cell::Air,
            CellCode::Water => Cell::Water,
            CellCode::Dirt => Cell::DIRT,
            CellCode::Solid(r, g, b) => Cell::Solid(Some(Rgb::new(r, g, b))),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
struct TableEntry {
    pos: [u16; 3],
    body: TableBody,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
enum TableBody {
    Uniform(CellCode),
    /// Offset and length into the chunk data section.
    Data {
        offset: u32,
        len: u32,
    },
}

/// Why a map could not be read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MapError {
    NotAMap,
    NewerVersion {
        file: u16,
        supported: u16,
    },
    Corrupt(String),
    Integrity {
        expected: ContentHash,
        actual: ContentHash,
    },
    World(WorldError),
}

impl core::fmt::Display for MapError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            MapError::NotAMap => f.write_str("this is not a WebSpades map (.wsmap) file"),
            MapError::NewerVersion { file, supported } => write!(
                f,
                "this map file is format version {file}, but this program supports up to version {supported}"
            ),
            MapError::Corrupt(why) => write!(f, "the map file is damaged: {why}"),
            MapError::Integrity { expected, actual } => write!(
                f,
                "integrity check failed: map contents hash to {} but the file says {}",
                actual.to_hex(),
                expected.to_hex()
            ),
            MapError::World(e) => write!(f, "invalid world in map file: {e}"),
        }
    }
}

impl std::error::Error for MapError {}

impl From<WorldError> for MapError {
    fn from(e: WorldError) -> Self {
        MapError::World(e)
    }
}

fn corrupt(why: impl core::fmt::Display) -> MapError {
    MapError::Corrupt(why.to_string())
}

/// Upper bound on a canonical dense chunk encoding.
const MAX_DENSE_LEN: usize = 1 + CHUNK_VOLUME / 4 + 4 + CHUNK_VOLUME * 5;

/// Canonical, uncompressed encoding of a chunk. Chunks whose blocks are all identical always
/// encode as uniform, whatever their storage.
fn canonical_chunk(chunk: &Chunk, out: &mut Vec<u8>) {
    let uniform = match chunk {
        Chunk::Uniform(cell) => Some(*cell),
        Chunk::Dense(dense) => dense.uniform_cell(),
    };
    match uniform {
        Some(cell) => {
            out.push(0);
            push_cell(cell, out);
        }
        None => {
            out.push(1);
            let mut kinds = [0u8; CHUNK_VOLUME / 4];
            let mut colours = Vec::new();
            for (i, cell) in chunk.cells().enumerate() {
                kinds[i / 4] |= cell.kind() << ((i % 4) * 2);
                if let Cell::Solid(Some(c)) = cell {
                    colours.push((i as u16, c));
                }
            }
            out.extend_from_slice(&kinds);
            out.extend_from_slice(&(colours.len() as u32).to_le_bytes());
            for (i, c) in colours {
                out.extend_from_slice(&i.to_le_bytes());
                out.extend_from_slice(&[c.r, c.g, c.b]);
            }
        }
    }
}

fn push_cell(cell: Cell, out: &mut Vec<u8>) {
    match cell {
        Cell::Air => out.push(0),
        Cell::Water => out.push(1),
        Cell::Solid(None) => out.push(2),
        Cell::Solid(Some(c)) => out.extend_from_slice(&[3, c.r, c.g, c.b]),
    }
}

fn parse_dense(bytes: &[u8]) -> Result<Chunk, MapError> {
    let (&tag, rest) = bytes.split_first().ok_or_else(|| corrupt("empty chunk"))?;
    if tag != 1 || rest.len() < CHUNK_VOLUME / 4 + 4 {
        return Err(corrupt("bad dense chunk header"));
    }
    let (kinds, rest) = rest.split_at(CHUNK_VOLUME / 4);
    let count = u32::from_le_bytes(rest[..4].try_into().unwrap()) as usize;
    let rest = &rest[4..];
    if rest.len() != count * 5 {
        return Err(corrupt("dense chunk colour list has the wrong length"));
    }
    let mut dense = DenseChunk::filled(Cell::Air);
    for i in 0..CHUNK_VOLUME {
        let cell = match (kinds[i / 4] >> ((i % 4) * 2)) & 0b11 {
            0 => Cell::Air,
            1 => Cell::DIRT,
            2 => Cell::Water,
            _ => return Err(corrupt("unknown block kind")),
        };
        dense.set(i, cell);
    }
    for entry in rest.as_chunks::<5>().0 {
        let index = u16::from_le_bytes([entry[0], entry[1]]) as usize;
        if index >= CHUNK_VOLUME || !dense.get(index).is_solid() {
            return Err(corrupt("colour for a block that is not solid"));
        }
        dense.set(
            index,
            Cell::Solid(Some(Rgb::new(entry[2], entry[3], entry[4]))),
        );
    }
    Ok(Chunk::Dense(Box::new(dense)))
}

/// Encode a chunk for storage or sending.
pub fn encode_chunk(chunk: &Chunk) -> ChunkBody {
    let mut raw = Vec::new();
    canonical_chunk(chunk, &mut raw);
    if raw[0] == 0 {
        let cell = match raw[1] {
            0 => Cell::Air,
            1 => Cell::Water,
            2 => Cell::DIRT,
            _ => Cell::Solid(Some(Rgb::new(raw[2], raw[3], raw[4]))),
        };
        ChunkBody::Uniform(cell.into())
    } else {
        ChunkBody::Compressed(ruzstd::encoding::compress_to_vec(
            &raw[..],
            ruzstd::encoding::CompressionLevel::Fastest,
        ))
    }
}

/// Decode a chunk produced by [`encode_chunk`].
pub fn decode_chunk(body: &ChunkBody) -> Result<Chunk, MapError> {
    match body {
        ChunkBody::Uniform(code) => Ok(Chunk::Uniform((*code).into())),
        ChunkBody::Compressed(frame) => {
            let decoder = ruzstd::decoding::StreamingDecoder::new(&frame[..]).map_err(corrupt)?;
            let mut raw = Vec::new();
            decoder
                .take(MAX_DENSE_LEN as u64 + 1)
                .read_to_end(&mut raw)
                .map_err(corrupt)?;
            if raw.len() > MAX_DENSE_LEN {
                return Err(corrupt("chunk is larger than possible"));
            }
            parse_dense(&raw)
        }
    }
}

/// The content hash of a world plus its metadata.
pub fn content_hash(world: &World, metadata: &MapMetadata) -> ContentHash {
    let mut hasher = blake3::Hasher::new();
    hasher.update(b"webspades-map-content-v1");
    let size = world.size();
    let fields = (
        [size.x, size.y, size.z],
        world.water_level(),
        metadata.clone(),
    );
    hasher.update(&postcard::to_stdvec(&fields).expect("in-memory encoding cannot fail"));
    let mut buf = Vec::with_capacity(MAX_DENSE_LEN);
    for (_, chunk) in world.chunks() {
        buf.clear();
        canonical_chunk(chunk, &mut buf);
        hasher.update(&buf);
    }
    ContentHash(*hasher.finalize().as_bytes())
}

/// A parsed `.wsmap` file whose chunks are still encoded. Servers forward these chunks to clients
/// without re-encoding them.
#[derive(Debug, Clone, PartialEq)]
pub struct MapFile {
    pub header: MapHeader,
    /// Every chunk that is not entirely air, in storage order.
    pub chunks: Vec<(ChunkPos, ChunkBody)>,
}

impl MapFile {
    /// Encode a world. All-air chunks are left out.
    pub fn from_world(world: &World, metadata: MapMetadata) -> Self {
        let size = world.size();
        let header = MapHeader {
            size: [size.x, size.y, size.z],
            water_level: world.water_level(),
            content_hash: content_hash(world, &metadata),
            metadata,
        };
        let chunks = world
            .chunks()
            .filter(|(_, c)| !c.is_all_air())
            .map(|(pos, c)| (pos, encode_chunk(c)))
            .collect();
        Self { header, chunks }
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut data = Vec::new();
        let table: Vec<TableEntry> = self
            .chunks
            .iter()
            .map(|(pos, body)| TableEntry {
                pos: [pos.x as u16, pos.y as u16, pos.z as u16],
                body: match body {
                    ChunkBody::Uniform(code) => TableBody::Uniform(*code),
                    ChunkBody::Compressed(frame) => {
                        let offset = data.len() as u32;
                        data.extend_from_slice(frame);
                        TableBody::Data {
                            offset,
                            len: frame.len() as u32,
                        }
                    }
                },
            })
            .collect();
        let header = postcard::to_stdvec(&self.header).expect("in-memory encoding cannot fail");
        let table = postcard::to_stdvec(&table).expect("in-memory encoding cannot fail");

        let mut out = Vec::with_capacity(16 + header.len() + table.len() + data.len());
        out.extend_from_slice(MAGIC);
        out.extend_from_slice(&FORMAT_VERSION.to_le_bytes());
        out.extend_from_slice(&(header.len() as u32).to_le_bytes());
        out.extend_from_slice(&header);
        out.extend_from_slice(&(table.len() as u32).to_le_bytes());
        out.extend_from_slice(&table);
        out.extend_from_slice(&data);
        out
    }

    /// Parse a file without decoding chunks or checking the hash.
    pub fn parse(bytes: &[u8]) -> Result<Self, MapError> {
        let rest = bytes.strip_prefix(MAGIC).ok_or(MapError::NotAMap)?;
        let (version, rest) = take_u16(rest)?;
        if version > FORMAT_VERSION {
            return Err(MapError::NewerVersion {
                file: version,
                supported: FORMAT_VERSION,
            });
        }
        let (header_len, rest) = take_u32(rest)?;
        let (header_bytes, rest) = take(rest, header_len as usize)?;
        let header = migrate_header(version, header_bytes)?;
        let (table_len, rest) = take_u32(rest)?;
        let (table_bytes, data) = take(rest, table_len as usize)?;
        let table: Vec<TableEntry> = postcard::from_bytes(table_bytes).map_err(corrupt)?;

        let chunks = table
            .into_iter()
            .map(|entry| {
                let pos = ChunkPos::new(
                    entry.pos[0] as i32,
                    entry.pos[1] as i32,
                    entry.pos[2] as i32,
                );
                let body = match entry.body {
                    TableBody::Uniform(code) => ChunkBody::Uniform(code),
                    TableBody::Data { offset, len } => {
                        let start = offset as usize;
                        let end = start
                            .checked_add(len as usize)
                            .filter(|end| *end <= data.len())
                            .ok_or_else(|| corrupt("chunk data runs past the end of the file"))?;
                        ChunkBody::Compressed(data[start..end].to_vec())
                    }
                };
                Ok((pos, body))
            })
            .collect::<Result<_, MapError>>()?;
        Ok(Self { header, chunks })
    }

    /// Decode every chunk into a world and verify the content hash.
    pub fn into_world(self) -> Result<(World, MapMetadata, ContentHash), MapError> {
        let [x, y, z] = self.header.size;
        let mut world = World::new(WorldSize::new(x, y, z))?;
        world.set_water_level(self.header.water_level)?;
        for (pos, body) in &self.chunks {
            if !world.size().contains_chunk(*pos) {
                return Err(corrupt("chunk outside the world"));
            }
            world.set_chunk_raw(*pos, decode_chunk(body)?);
        }
        world.mark_loaded();
        let actual = content_hash(&world, &self.header.metadata);
        if actual != self.header.content_hash {
            return Err(MapError::Integrity {
                expected: self.header.content_hash,
                actual,
            });
        }
        Ok((world, self.header.metadata, actual))
    }
}

/// Read headers from older format versions into the current header type.
fn migrate_header(version: u16, bytes: &[u8]) -> Result<MapHeader, MapError> {
    match version {
        // Version 1 is current. Future versions add arms that read the old layout and convert it.
        1 => postcard::from_bytes(bytes).map_err(corrupt),
        _ => Err(corrupt(format!("unknown format version {version}"))),
    }
}

fn take(bytes: &[u8], n: usize) -> Result<(&[u8], &[u8]), MapError> {
    (bytes.len() >= n)
        .then(|| bytes.split_at(n))
        .ok_or_else(|| corrupt("file ends too early"))
}

fn take_u16(bytes: &[u8]) -> Result<(u16, &[u8]), MapError> {
    let (head, rest) = take(bytes, 2)?;
    Ok((u16::from_le_bytes(head.try_into().unwrap()), rest))
}

fn take_u32(bytes: &[u8]) -> Result<(u32, &[u8]), MapError> {
    let (head, rest) = take(bytes, 4)?;
    Ok((u32::from_le_bytes(head.try_into().unwrap()), rest))
}

/// Encode a world and its metadata as `.wsmap` bytes.
pub fn save(world: &World, metadata: MapMetadata) -> Vec<u8> {
    MapFile::from_world(world, metadata).to_bytes()
}

/// Read `.wsmap` bytes, verifying integrity.
pub fn load(bytes: &[u8]) -> Result<(World, MapMetadata, ContentHash), MapError> {
    MapFile::parse(bytes)?.into_world()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coords::BlockPos;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    fn sample() -> (World, MapMetadata) {
        let mut world = World::new(WorldSize::new(64, 64, 64)).unwrap();
        world.set_water_level(Some(4)).unwrap();
        for x in 0..64 {
            for y in 0..64 {
                for z in 2..=4 {
                    world.set_cell_raw(BlockPos::new(x, y, z), Cell::Water);
                }
            }
        }
        for z in 5..20 {
            world.set_cell_raw(BlockPos::new(10, 10, z), Cell::DIRT);
            world.set_cell_raw(
                BlockPos::new(11, 10, z),
                Cell::Solid(Some(Rgb::new(z as u8, 100, 200))),
            );
        }
        let metadata = MapMetadata {
            name: "Test".into(),
            author: "Someone".into(),
            description: "A test map".into(),
            fog_colour: 0x112233,
            spawns: vec![TeamSpawn {
                team: 0,
                areas: vec![Area {
                    min: [1.0, 1.0, 3.0],
                    max: [5.0, 5.0, 4.0],
                }],
            }],
        };
        (world, metadata)
    }

    fn assert_same_world(a: &World, b: &World) {
        assert_eq!(a.size(), b.size());
        assert_eq!(a.water_level(), b.water_level());
        for ((pa, ca), (pb, cb)) in a.chunks().zip(b.chunks()) {
            assert_eq!(pa, pb);
            assert!(ca.cells().eq(cb.cells()), "chunk {pa:?} differs");
        }
    }

    #[test]
    fn round_trip() {
        let (world, metadata) = sample();
        let bytes = save(&world, metadata.clone());
        let (loaded, loaded_meta, hash) = load(&bytes).unwrap();
        assert_same_world(&world, &loaded);
        assert_eq!(loaded_meta, metadata);
        assert_eq!(hash, content_hash(&world, &metadata));
    }

    #[test]
    fn not_a_map_file() {
        assert_eq!(load(b"PNG garbage").unwrap_err(), MapError::NotAMap);
    }

    #[test]
    fn file_from_newer_version() {
        let (world, metadata) = sample();
        let mut bytes = save(&world, metadata);
        bytes[6..8].copy_from_slice(&2u16.to_le_bytes());
        let err = load(&bytes).unwrap_err();
        assert_eq!(
            err,
            MapError::NewerVersion {
                file: 2,
                supported: 1
            }
        );
        let msg = err.to_string();
        assert!(msg.contains("version 2") && msg.contains("version 1"));
    }

    #[test]
    fn recompression_keeps_the_hash() {
        let (world, metadata) = sample();
        let mut file = MapFile::from_world(&world, metadata.clone());
        // Re-wrap every dense chunk without compression: different bytes, same contents.
        for (_, body) in &mut file.chunks {
            if let ChunkBody::Compressed(_) = body {
                let mut raw = Vec::new();
                canonical_chunk(&decode_chunk(body).unwrap(), &mut raw);
                *body = ChunkBody::Compressed(ruzstd::encoding::compress_to_vec(
                    &raw[..],
                    ruzstd::encoding::CompressionLevel::Uncompressed,
                ));
            }
        }
        let a = save(&world, metadata);
        let b = file.to_bytes();
        assert_ne!(a, b);
        assert_eq!(load(&a).unwrap().2, load(&b).unwrap().2);
    }

    #[test]
    fn one_block_changes_the_hash() {
        let (mut world, metadata) = sample();
        let before = content_hash(&world, &metadata);
        world
            .place_block(BlockPos::new(30, 30, 30), Rgb::new(1, 2, 3))
            .unwrap();
        assert_ne!(before, content_hash(&world, &metadata));
    }

    #[test]
    fn storage_does_not_change_the_hash() {
        let (mut world, metadata) = sample();
        let before = content_hash(&world, &metadata);
        world.compact();
        assert_eq!(before, content_hash(&world, &metadata));
    }

    #[test]
    fn corrupted_download() {
        let (world, metadata) = sample();
        let mut file = MapFile::from_world(&world, metadata);
        // Damage the first dense chunk in a way that still decodes.
        let (_, body) = file
            .chunks
            .iter_mut()
            .find(|(_, b)| matches!(b, ChunkBody::Compressed(_)))
            .unwrap();
        let mut chunk = decode_chunk(body).unwrap();
        chunk.set(5000, Cell::Solid(Some(Rgb::new(9, 9, 9))));
        *body = encode_chunk(&chunk);
        let err = load(&file.to_bytes()).unwrap_err();
        assert!(matches!(err, MapError::Integrity { .. }), "{err:?}");

        // Truncated file.
        let bytes = save(&world, MapMetadata::default());
        assert!(matches!(
            load(&bytes[..bytes.len() - 10]).unwrap_err(),
            MapError::Corrupt(_)
        ));
    }
}
