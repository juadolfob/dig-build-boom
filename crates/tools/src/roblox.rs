//! Roblox map packages, version 2 (see `world/map-format` and the `support-large-maps` design).
//!
//! A package is a folder that Rojo turns into string values:
//! - `header.txt`: JSON with the format version, size, water level, metadata, regions and
//!   overview;
//! - `r_<x>_<y>_<part>.txt`: one 64 m × 64 m region (4 × 4 chunk columns, full height) in the
//!   game's 16 m chunk encoding, compressed with zstd (content size in the frame header, which
//!   Roblox's decompressor needs) and encoded as Base64, split into parts of at most
//!   [`MAX_PART_CHARS`] characters;
//! - `overview_<part>.txt`: the overview image (top colour and height per pixel), same encoding.
//!
//! Chunk encoding (little-endian), chunks of a region in z, y, x order:
//! - `u8 0` uniform: `u32` cell value;
//! - `u8 2` layered: 16 × `u32` layer values (each horizontal 1 m layer uniform);
//! - `u8 1` dense: `u32` default colour (`0xFFFFFFFF` none), 1024 bytes of 2-bit kinds
//!   (0 air, 1 water, 2 dirt, 3 solid), `u16 n` + n × (`u16` cell, r, g, b) sorted by cell,
//!   `u16 s` + s × (`u16` cell, 8 × `u32` block values).
//!
//! Cell values: kind in the top byte (0 air, 1 water, 2 solid with the RGB colour in the low 24
//! bits, 3 solid without a stored colour).

use std::collections::HashMap;
use std::path::Path;

use base64::Engine as _;
use serde::Serialize;
use webspades_sim::block::Cell;
use webspades_sim::map::MapMetadata;
use webspades_sim::{BlockPos, ChunkPos, World};

pub const PACKAGE_VERSION: u32 = 2;
/// Chunk edge in 1 m cells.
pub const CHUNK_CELLS: usize = 16;
pub const CHUNK_VOLUME: usize = CHUNK_CELLS * CHUNK_CELLS * CHUNK_CELLS;
/// Region edge in chunks (64 m).
pub const REGION_CHUNKS: u32 = 4;
/// Longest stored text per part.
pub const MAX_PART_CHARS: usize = 200_000;
/// zstd level used for regions (slow to compress, fast to decompress).
pub const ZSTD_LEVEL: i32 = 19;
/// Largest overview edge in pixels.
pub const OVERVIEW_MAX: u32 = 512;
/// Overview pixels without any block.
pub const OVERVIEW_EMPTY: u8 = 255;
/// Water as drawn on maps (the game's water colour).
pub const WATER_COLOUR: u32 = 0x2E6EA8;

pub const KIND_AIR: u32 = 0;
pub const KIND_WATER: u32 = 1;
pub const KIND_SOLID: u32 = 2;
pub const KIND_DIRT: u32 = 3;

pub const AIR: u32 = 0;
pub const WATER: u32 = KIND_WATER << 24;
pub const DIRT: u32 = KIND_DIRT << 24;

pub fn solid(rgb: u32) -> u32 {
    KIND_SOLID << 24 | (rgb & 0xFF_FFFF)
}

/// The stored value of a single 0.5 m block.
pub fn encode_cell(cell: Cell) -> u32 {
    match cell {
        Cell::Air => AIR,
        Cell::Water => WATER,
        Cell::Solid(Some(c)) => solid(c.to_hex()),
        Cell::Solid(None) => DIRT,
    }
}

/// 2-bit kind used in dense chunks.
fn kind2(value: u32) -> u8 {
    match value {
        AIR => 0,
        WATER => 1,
        DIRT => 2,
        _ => 3,
    }
}

/// The cells of one 16 m chunk: a value per 1 m cell (index x + 16·(y + 16·z)), and the cells
/// whose 8 blocks differ (index, block values in order dx + 2·dy + 4·dz).
#[derive(Debug, Clone)]
pub struct ChunkCells {
    pub cells: Vec<u32>,
    pub splits: Vec<(u16, [u32; 8])>,
}

impl ChunkCells {
    pub fn filled(value: u32) -> Self {
        Self {
            cells: vec![value; CHUNK_VOLUME],
            splits: Vec::new(),
        }
    }
}

/// Append one chunk in the chunk encoding.
pub fn encode_chunk(chunk: &ChunkCells, out: &mut Vec<u8>) {
    let split_at: HashMap<u16, ()> = chunk.splits.iter().map(|(i, _)| (*i, ())).collect();
    let first = chunk.cells[0];
    if chunk.splits.is_empty() && chunk.cells.iter().all(|c| *c == first) {
        out.push(0);
        out.extend_from_slice(&first.to_le_bytes());
        return;
    }
    if chunk.splits.is_empty() {
        let layered = (0..CHUNK_CELLS).all(|z| {
            let layer = &chunk.cells[z * 256..z * 256 + 256];
            layer.iter().all(|c| *c == layer[0])
        });
        if layered {
            out.push(2);
            for z in 0..CHUNK_CELLS {
                out.extend_from_slice(&chunk.cells[z * 256].to_le_bytes());
            }
            return;
        }
    }
    // Dense: the most common solid colour becomes the default.
    let mut votes: HashMap<u32, usize> = HashMap::new();
    for (i, c) in chunk.cells.iter().enumerate() {
        if c >> 24 == KIND_SOLID && !split_at.contains_key(&(i as u16)) {
            *votes.entry(*c & 0xFF_FFFF).or_default() += 1;
        }
    }
    let default = votes
        .iter()
        .max_by_key(|(rgb, n)| (**n, std::cmp::Reverse(**rgb)))
        .map(|(rgb, _)| *rgb);
    out.push(1);
    out.extend_from_slice(&default.unwrap_or(0xFFFF_FFFF).to_le_bytes());
    let mut kinds = [0u8; CHUNK_VOLUME / 4];
    let mut entries: Vec<(u16, u32)> = Vec::new();
    for (i, c) in chunk.cells.iter().enumerate() {
        let k = if split_at.contains_key(&(i as u16)) {
            3
        } else {
            kind2(*c)
        };
        kinds[i / 4] |= k << ((i % 4) * 2);
        if k == 3 && !split_at.contains_key(&(i as u16)) && Some(c & 0xFF_FFFF) != default {
            entries.push((i as u16, c & 0xFF_FFFF));
        }
    }
    out.extend_from_slice(&kinds);
    out.extend_from_slice(&(entries.len() as u16).to_le_bytes());
    for (i, rgb) in entries {
        out.extend_from_slice(&i.to_le_bytes());
        out.extend_from_slice(&[(rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8]);
    }
    let mut splits = chunk.splits.clone();
    splits.sort_by_key(|(i, _)| *i);
    out.extend_from_slice(&(splits.len() as u16).to_le_bytes());
    for (i, blocks) in splits {
        out.extend_from_slice(&i.to_le_bytes());
        for b in blocks {
            out.extend_from_slice(&b.to_le_bytes());
        }
    }
}

/// The cells of the 16 m chunk at chunk coordinates (cx, cy, cz) of a world of 0.5 m blocks.
pub fn world_chunk(world: &World, cx: i32, cy: i32, cz: i32) -> ChunkCells {
    use webspades_sim::Chunk;
    // A sim chunk is 32³ blocks: the same 16 m as a package chunk.
    let chunk = match world.chunk(ChunkPos::new(cx, cy, cz)) {
        None => return ChunkCells::filled(AIR),
        Some(Chunk::Uniform(cell)) => return ChunkCells::filled(encode_cell(*cell)),
        Some(chunk) => chunk,
    };
    let mut out = ChunkCells::filled(AIR);
    for z in 0..CHUNK_CELLS {
        for y in 0..CHUNK_CELLS {
            for x in 0..CHUNK_CELLS {
                let blocks: [u32; 8] = std::array::from_fn(|i| {
                    let (bx, by, bz) = (x * 2 + (i & 1), y * 2 + ((i >> 1) & 1), z * 2 + (i >> 2));
                    encode_cell(chunk.get(bx + 32 * (by + 32 * bz)))
                });
                let index = x + 16 * (y + 16 * z);
                if blocks.iter().all(|b| *b == blocks[0]) {
                    out.cells[index] = blocks[0];
                } else {
                    out.cells[index] = solid(0);
                    out.splits.push((index as u16, blocks));
                }
            }
        }
    }
    out
}

/// Top of each 1 m column of a map: (colour, height in metres), or `None` for empty columns.
pub type TopMap = Vec<Option<(u32, u8)>>;

/// Overview image: the smallest power-of-two metres per pixel that keeps it within
/// [`OVERVIEW_MAX`] pixels, each pixel the highest column top in its area.
pub fn overview(top: &TopMap, width_m: u32, height_m: u32) -> Vec<u8> {
    let mut mpp = 1;
    while width_m / mpp > OVERVIEW_MAX || height_m / mpp > OVERVIEW_MAX {
        mpp *= 2;
    }
    let (w, h) = (width_m.div_ceil(mpp), height_m.div_ceil(mpp));
    let mut out = Vec::with_capacity(5 + (w * h * 4) as usize);
    out.extend_from_slice(&(w as u16).to_le_bytes());
    out.extend_from_slice(&(h as u16).to_le_bytes());
    out.push(mpp as u8);
    for py in 0..h {
        for px in 0..w {
            let mut best: Option<(u32, u8)> = None;
            for y in py * mpp..((py + 1) * mpp).min(height_m) {
                for x in px * mpp..((px + 1) * mpp).min(width_m) {
                    if let Some((rgb, z)) = top[(x + y * width_m) as usize]
                        && best.is_none_or(|(_, bz)| z > bz)
                    {
                        best = Some((rgb, z));
                    }
                }
            }
            match best {
                Some((rgb, z)) => {
                    out.extend_from_slice(&[(rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8, z])
                }
                None => out.extend_from_slice(&[0, 0, 0, OVERVIEW_EMPTY]),
            }
        }
    }
    out
}

/// Column tops of a world of 0.5 m blocks, sampled per 1 m column.
pub fn world_top_map(world: &World) -> TopMap {
    let size = world.size();
    let (w, h) = (size.x / 2, size.y / 2);
    let mut top = vec![None; (w * h) as usize];
    for y in 0..h {
        for x in 0..w {
            let (bx, by) = (x as i32 * 2, y as i32 * 2);
            for z in (0..size.z as i32).rev() {
                let pos = BlockPos::new(bx, by, z);
                let cell = world.cell(pos);
                if cell != Cell::Air {
                    let rgb = match cell {
                        // The bare floor is the sea.
                        _ if z < webspades_sim::world::FLOOR_LAYERS => WATER_COLOUR,
                        Cell::Water => WATER_COLOUR,
                        _ => match cell.resolve(pos, size.z) {
                            webspades_sim::Block::Solid(c) => c.to_hex(),
                            _ => 0,
                        },
                    };
                    top[(x + y * w) as usize] = Some((rgb, (z / 2).min(254) as u8));
                    break;
                }
            }
        }
    }
    top
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct Header<'a> {
    format: &'static str,
    version: u32,
    name: &'a str,
    author: &'a str,
    description: &'a str,
    fog_colour: u32,
    /// World size in 0.5 m blocks.
    size: [u32; 3],
    water_level: Option<i32>,
    region_cells: u32,
    chunk_cells: u32,
    spawns: Vec<Spawn>,
    regions: Vec<RegionEntry>,
    overview: OverviewEntry,
}

#[derive(Debug, Serialize)]
struct Spawn {
    team: u8,
    areas: Vec<[[f32; 3]; 2]>,
}

#[derive(Debug, Serialize)]
struct RegionEntry {
    x: u32,
    y: u32,
    parts: usize,
    /// Uncompressed payload size in bytes.
    bytes: usize,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct OverviewEntry {
    parts: usize,
    width: u32,
    height: u32,
    metres_per_pixel: u32,
}

/// A package ready to be written: file names and their text.
#[derive(Debug)]
pub struct Package {
    pub files: Vec<(String, String)>,
    /// Total uncompressed region payload bytes.
    pub raw_bytes: usize,
    pub split_cells: usize,
    pub dense_chunks: usize,
}

impl Package {
    pub fn total_chars(&self) -> usize {
        self.files.iter().map(|(_, t)| t.len()).sum()
    }

    /// Write every file into `dir`, replacing any previous package there.
    pub fn write(&self, dir: &Path) -> std::io::Result<()> {
        if dir.exists() {
            for entry in std::fs::read_dir(dir)? {
                let path = entry?.path();
                if path.extension().is_some_and(|e| e == "txt") {
                    std::fs::remove_file(path)?;
                }
            }
        }
        std::fs::create_dir_all(dir)?;
        for (name, text) in &self.files {
            std::fs::write(dir.join(name), text)?;
        }
        Ok(())
    }
}

/// One region after encoding and compression.
struct EncodedRegion {
    x: u32,
    y: u32,
    parts: Vec<String>,
    bytes: usize,
    splits: usize,
    dense: usize,
}

/// Compress and Base64-encode a payload, split into parts.
fn pack(payload: &[u8]) -> std::io::Result<Vec<String>> {
    let compressed = zstd::bulk::compress(payload, ZSTD_LEVEL)?;
    let text = base64::engine::general_purpose::STANDARD.encode(&compressed);
    // Base64 text is ASCII, so splitting at a multiple of 4 keeps each part decodable after
    // the loader joins them back together.
    let part_len = MAX_PART_CHARS - MAX_PART_CHARS % 4;
    Ok(text
        .as_bytes()
        .chunks(part_len)
        .map(|c| std::str::from_utf8(c).expect("base64 is ascii").to_owned())
        .collect())
}

/// Map dimensions and metadata for building a package.
#[derive(Debug, Clone)]
pub struct PackageInfo<'a> {
    /// Size in 0.5 m blocks.
    pub size: [u32; 3],
    pub water_level: Option<i32>,
    pub metadata: &'a MapMetadata,
}

/// Build a package from a function giving each chunk's cells and the map's column tops.
/// Regions are encoded and compressed on all CPU cores.
pub fn build<F>(info: &PackageInfo, chunk: F, top: &TopMap) -> std::io::Result<Package>
where
    F: Fn(u32, u32, u32) -> ChunkCells + Sync,
{
    let [sx, sy, sz] = info.size;
    let (kx, ky, kz) = (sx / 32, sy / 32, sz / 32);
    let regions_x = kx.div_ceil(REGION_CHUNKS);
    let regions_y = ky.div_ceil(REGION_CHUNKS);
    let jobs: Vec<(u32, u32)> = (0..regions_y)
        .flat_map(|ry| (0..regions_x).map(move |rx| (rx, ry)))
        .collect();
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get());
    let results: Vec<std::io::Result<EncodedRegion>> = std::thread::scope(|scope| {
        let handles: Vec<_> = (0..threads)
            .map(|t| {
                let jobs = &jobs;
                let chunk = &chunk;
                scope.spawn(move || {
                    let mut out = Vec::new();
                    for (i, (rx, ry)) in jobs.iter().enumerate() {
                        if i % threads != t {
                            continue;
                        }
                        let mut payload = Vec::new();
                        let (mut splits, mut dense) = (0, 0);
                        for cz in 0..kz {
                            for cy in ry * REGION_CHUNKS..((ry + 1) * REGION_CHUNKS).min(ky) {
                                for cx in rx * REGION_CHUNKS..((rx + 1) * REGION_CHUNKS).min(kx) {
                                    let cells = chunk(cx, cy, cz);
                                    splits += cells.splits.len();
                                    let before = payload.len();
                                    encode_chunk(&cells, &mut payload);
                                    if payload[before] == 1 {
                                        dense += 1;
                                    }
                                }
                            }
                        }
                        out.push(pack(&payload).map(|parts| EncodedRegion {
                            x: *rx,
                            y: *ry,
                            parts,
                            bytes: payload.len(),
                            splits,
                            dense,
                        }));
                    }
                    out
                })
            })
            .collect();
        handles
            .into_iter()
            .flat_map(|h| h.join().expect("worker"))
            .collect()
    });

    let mut files = Vec::new();
    let mut entries = Vec::new();
    let (mut raw_bytes, mut split_cells, mut dense_chunks) = (0, 0, 0);
    let mut results: Vec<_> = results.into_iter().collect::<Result<_, _>>()?;
    results.sort_by_key(|r| (r.y, r.x));
    for region in results {
        raw_bytes += region.bytes;
        split_cells += region.splits;
        dense_chunks += region.dense;
        entries.push(RegionEntry {
            x: region.x,
            y: region.y,
            parts: region.parts.len(),
            bytes: region.bytes,
        });
        for (k, part) in region.parts.into_iter().enumerate() {
            files.push((format!("r_{}_{}_{}.txt", region.x, region.y, k + 1), part));
        }
    }

    let overview_payload = overview(top, sx / 2, sy / 2);
    let w = u16::from_le_bytes([overview_payload[0], overview_payload[1]]) as u32;
    let h = u16::from_le_bytes([overview_payload[2], overview_payload[3]]) as u32;
    let mpp = overview_payload[4] as u32;
    let overview_parts = pack(&overview_payload)?;
    for (k, part) in overview_parts.iter().enumerate() {
        files.push((format!("overview_{}.txt", k + 1), part.clone()));
    }

    let metadata = info.metadata;
    let header = Header {
        format: "webspades-map-package",
        version: PACKAGE_VERSION,
        name: &metadata.name,
        author: &metadata.author,
        description: &metadata.description,
        fog_colour: metadata.fog_colour,
        size: [sx, sy, sz],
        water_level: info.water_level,
        region_cells: REGION_CHUNKS * CHUNK_CELLS as u32,
        chunk_cells: CHUNK_CELLS as u32,
        spawns: metadata
            .spawns
            .iter()
            .map(|s| Spawn {
                team: s.team,
                areas: s.areas.iter().map(|a| [a.min, a.max]).collect(),
            })
            .collect(),
        regions: entries,
        overview: OverviewEntry {
            parts: overview_parts.len(),
            width: w,
            height: h,
            metres_per_pixel: mpp,
        },
    };
    let json = serde_json::to_string_pretty(&header).map_err(std::io::Error::other)?;
    files.insert(0, ("header.txt".to_owned(), json));
    Ok(Package {
        files,
        raw_bytes,
        split_cells,
        dense_chunks,
    })
}

/// Build the package for a world of 0.5 m blocks.
pub fn export(world: &World, metadata: &MapMetadata) -> std::io::Result<Package> {
    let size = world.size();
    let info = PackageInfo {
        size: [size.x, size.y, size.z],
        water_level: world.water_level(),
        metadata,
    };
    let top = world_top_map(world);
    build(
        &info,
        |cx, cy, cz| world_chunk(world, cx as i32, cy as i32, cz as i32),
        &top,
    )
}

/// A short summary of a world for cross-checking a package from other tools: per kind, the
/// number of 0.5 m blocks, plus a few probe blocks.
pub fn summary(world: &World, probes: &[BlockPos]) -> String {
    use std::fmt::Write as _;
    let size = world.size();
    let mut counts = [0u64; 4];
    for z in 0..size.z as i32 {
        for y in 0..size.y as i32 {
            for x in 0..size.x as i32 {
                let kind = encode_cell(world.cell(BlockPos::new(x, y, z))) >> 24;
                counts[kind as usize] += 1;
            }
        }
    }
    let mut out = String::new();
    let _ = writeln!(
        out,
        "{{\"air\":{},\"water\":{},\"solid\":{},\"dirt\":{},\"probes\":[",
        counts[0], counts[1], counts[2], counts[3]
    );
    for (i, p) in probes.iter().enumerate() {
        let sep = if i + 1 == probes.len() { "" } else { "," };
        let _ = writeln!(
            out,
            "  [{},{},{},{}]{sep}",
            p.x,
            p.y,
            p.z,
            encode_cell(world.cell(*p))
        );
    }
    out.push_str("]}\n");
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use webspades_sim::WorldSize;
    use webspades_sim::block::Rgb;

    #[test]
    fn chunk_kinds_and_default_colour() {
        let mut world = World::new(WorldSize::new(64, 64, 64)).unwrap();
        // The bottom chunk is layered (floor + air); a coloured block makes it dense.
        let floor = world_chunk(&world, 0, 0, 0);
        let mut out = Vec::new();
        encode_chunk(&floor, &mut out);
        assert_eq!(out[0], 2, "layered");
        world.set_cell_raw(
            BlockPos::new(10, 10, 10),
            Cell::Solid(Some(Rgb::from_hex(0x112233))),
        );
        for (x, y) in [(20, 20), (21, 20), (20, 21), (21, 21)] {
            for z in 20..22 {
                world.set_cell_raw(
                    BlockPos::new(x, y, z),
                    Cell::Solid(Some(Rgb::from_hex(0xABCDEF))),
                );
            }
        }
        let cells = world_chunk(&world, 0, 0, 0);
        assert_eq!(
            cells.splits.len(),
            1,
            "the lone 0.5 m block splits its cell"
        );
        let mut out = Vec::new();
        encode_chunk(&cells, &mut out);
        assert_eq!(out[0], 1, "dense");
        let default = u32::from_le_bytes(out[1..5].try_into().unwrap());
        assert_eq!(
            default, 0xABCDEF,
            "the only whole coloured cell is the default"
        );
        let n = u16::from_le_bytes(out[5 + 1024..5 + 1026].try_into().unwrap());
        assert_eq!(n, 0, "no entries needed");
        let empty = world_chunk(&world, 1, 1, 1);
        let mut out = Vec::new();
        encode_chunk(&empty, &mut out);
        assert_eq!(out, vec![0, 0, 0, 0, 0], "uniform air");
    }

    #[test]
    fn package_has_content_size_and_overview() {
        let world = World::new(WorldSize::new(256, 256, 64)).unwrap();
        let package = export(&world, &MapMetadata::default()).unwrap();
        assert_eq!(package.files[0].0, "header.txt");
        assert_eq!(
            package.files.len(),
            1 + 4 + 1,
            "2 × 2 regions and the overview"
        );
        let engine = base64::engine::general_purpose::STANDARD;
        let frame = engine.decode(&package.files[1].1).unwrap();
        let size = zstd::zstd_safe::get_frame_content_size(&frame).unwrap();
        // A region of a 32 m tall world: 16 layered floor chunks and 16 uniform air chunks.
        assert_eq!(size, Some(16 * 65 + 16 * 5));
        let header: serde_json::Value = serde_json::from_str(&package.files[0].1).unwrap();
        assert_eq!(header["version"], 2);
        assert_eq!(header["overview"]["width"], 128);
        assert_eq!(header["overview"]["metresPerPixel"], 1);
    }

    #[test]
    fn overview_picks_the_highest_top_per_pixel() {
        // 1024 m wide: 2 m per pixel.
        let mut top: TopMap = vec![None; 1024 * 4];
        top[0] = Some((0x111111, 5));
        top[1] = Some((0x222222, 9));
        let image = overview(&top, 1024, 4);
        assert_eq!(&image[0..5], &[0, 2, 2, 0, 2]);
        assert_eq!(&image[5..9], &[0x22, 0x22, 0x22, 9]);
    }
}
