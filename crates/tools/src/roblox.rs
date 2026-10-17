//! Export a world as a Roblox map package (see `world/map-format`, "Roblox map package").
//!
//! A package is a folder that Rojo turns into string values:
//! - `header.txt`: JSON with the format version, size, water level, metadata and region list;
//! - `r_<x>_<y>_<part>.txt`: one 64 m × 64 m column region of 1 m cells, compressed with zstd
//!   (with the content size in the frame header, which Roblox's decompressor requires) and
//!   encoded as Base64, split into parts of at most [`MAX_PART_CHARS`] characters.
//!
//! Region payload (little-endian u32s):
//! - one value per 1 m cell, z slowest, then y, then x;
//! - a split count, then for each split cell its index in the array above and its 8 blocks
//!   (index = dx + 2·dy + 4·dz).
//!
//! Cell values: kind in the top byte (0 air, 1 water, 2 solid with the RGB colour in the low 24
//! bits, 3 solid without a stored colour, 4 split).

use std::fmt::Write as _;
use std::path::Path;

use base64::Engine as _;
use serde::Serialize;
use webspades_sim::block::Cell;
use webspades_sim::map::MapMetadata;
use webspades_sim::{BlockPos, World};

pub const PACKAGE_VERSION: u32 = 1;
/// Region edge length in 1 m cells.
pub const REGION_CELLS: u32 = 64;
/// Longest stored text per part.
pub const MAX_PART_CHARS: usize = 200_000;
/// zstd level used for regions (slow to compress, fast to decompress).
pub const ZSTD_LEVEL: i32 = 19;

pub const KIND_AIR: u32 = 0;
pub const KIND_WATER: u32 = 1;
pub const KIND_SOLID: u32 = 2;
pub const KIND_DIRT: u32 = 3;
pub const KIND_SPLIT: u32 = 4;

/// The stored value of a single 0.5 m block.
pub fn encode_cell(cell: Cell) -> u32 {
    match cell {
        Cell::Air => KIND_AIR << 24,
        Cell::Water => KIND_WATER << 24,
        Cell::Solid(Some(c)) => KIND_SOLID << 24 | c.to_hex(),
        Cell::Solid(None) => KIND_DIRT << 24,
    }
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
    spawns: Vec<Spawn>,
    regions: Vec<RegionEntry>,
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

/// A package ready to be written: file names and their text.
#[derive(Debug)]
pub struct Package {
    pub files: Vec<(String, String)>,
    /// Total uncompressed payload bytes over all regions.
    pub raw_bytes: usize,
    pub split_cells: usize,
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

/// The 8 blocks of the 1 m cell (cx, cy, cz), in package order.
fn cell_blocks(world: &World, cx: i32, cy: i32, cz: i32) -> [u32; 8] {
    std::array::from_fn(|i| {
        let i = i as i32;
        let pos = BlockPos::new(cx * 2 + (i & 1), cy * 2 + ((i >> 1) & 1), cz * 2 + ((i >> 2) & 1));
        encode_cell(world.cell(pos))
    })
}

/// The uncompressed payload of one region and its number of split cells.
pub fn region_payload(world: &World, rx: u32, ry: u32) -> (Vec<u8>, usize) {
    let size = world.size();
    let (cells_x, cells_y, cells_z) = (size.x / 2, size.y / 2, size.z / 2);
    let x0 = rx * REGION_CELLS;
    let y0 = ry * REGION_CELLS;
    let w = REGION_CELLS.min(cells_x - x0);
    let d = REGION_CELLS.min(cells_y - y0);
    let mut values = Vec::with_capacity((w * d * cells_z) as usize * 4);
    let mut splits = Vec::new();
    let mut index = 0u32;
    for z in 0..cells_z {
        for y in y0..y0 + d {
            for x in x0..x0 + w {
                let blocks = cell_blocks(world, x as i32, y as i32, z as i32);
                let value = if blocks.iter().all(|b| *b == blocks[0]) {
                    blocks[0]
                } else {
                    splits.push((index, blocks));
                    KIND_SPLIT << 24
                };
                values.extend_from_slice(&value.to_le_bytes());
                index += 1;
            }
        }
    }
    values.extend_from_slice(&(splits.len() as u32).to_le_bytes());
    for (i, blocks) in &splits {
        values.extend_from_slice(&i.to_le_bytes());
        for b in blocks {
            values.extend_from_slice(&b.to_le_bytes());
        }
    }
    (values, splits.len())
}

/// Build the package for a world.
pub fn export(world: &World, metadata: &MapMetadata) -> Result<Package, std::io::Error> {
    let size = world.size();
    let regions_x = (size.x / 2).div_ceil(REGION_CELLS);
    let regions_y = (size.y / 2).div_ceil(REGION_CELLS);
    let engine = base64::engine::general_purpose::STANDARD;

    let mut files = Vec::new();
    let mut entries = Vec::new();
    let mut raw_bytes = 0;
    let mut split_cells = 0;
    for ry in 0..regions_y {
        for rx in 0..regions_x {
            let (payload, splits) = region_payload(world, rx, ry);
            raw_bytes += payload.len();
            split_cells += splits;
            let compressed = zstd::bulk::compress(&payload, ZSTD_LEVEL)?;
            let text = engine.encode(&compressed);
            // Base64 text is ASCII, so splitting at any multiple of 4 keeps each part decodable
            // after the loader joins them back together.
            let part_len = MAX_PART_CHARS - MAX_PART_CHARS % 4;
            let parts: Vec<&str> = text
                .as_bytes()
                .chunks(part_len)
                .map(|c| std::str::from_utf8(c).expect("base64 is ascii"))
                .collect();
            for (k, part) in parts.iter().enumerate() {
                files.push((format!("r_{rx}_{ry}_{}.txt", k + 1), (*part).to_owned()));
            }
            entries.push(RegionEntry {
                x: rx,
                y: ry,
                parts: parts.len(),
                bytes: payload.len(),
            });
        }
    }

    let header = Header {
        format: "webspades-map-package",
        version: PACKAGE_VERSION,
        name: &metadata.name,
        author: &metadata.author,
        description: &metadata.description,
        fog_colour: metadata.fog_colour,
        size: [size.x, size.y, size.z],
        water_level: world.water_level(),
        region_cells: REGION_CELLS,
        spawns: metadata
            .spawns
            .iter()
            .map(|s| Spawn {
                team: s.team,
                areas: s.areas.iter().map(|a| [a.min, a.max]).collect(),
            })
            .collect(),
        regions: entries,
    };
    let json = serde_json::to_string_pretty(&header).map_err(std::io::Error::other)?;
    files.insert(0, ("header.txt".to_owned(), json));
    Ok(Package {
        files,
        raw_bytes,
        split_cells,
    })
}

/// A short summary of a world for cross-checking a package from other tools: per kind, the
/// number of 0.5 m blocks, plus a few probe blocks.
pub fn summary(world: &World, probes: &[BlockPos]) -> String {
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
    use webspades_sim::block::Rgb;
    use webspades_sim::WorldSize;

    #[test]
    fn uniform_and_split_cells() {
        let mut world = World::new(WorldSize::new(64, 64, 32)).unwrap();
        world.set_cell_raw(BlockPos::new(10, 10, 10), Cell::Solid(Some(Rgb::from_hex(0x112233))));
        for (x, y, z) in [(20, 20, 20), (21, 20, 20), (20, 21, 20), (21, 21, 20)] {
            for dz in 0..2 {
                world.set_cell_raw(BlockPos::new(x, y, z + dz), Cell::Water);
            }
        }
        let (payload, splits) = region_payload(&world, 0, 0);
        assert_eq!(splits, 1, "only the lone coloured block splits a cell");
        let cells = 32 * 32 * 16;
        assert_eq!(payload.len(), cells * 4 + 4 + 36);
        let at = |cx: usize, cy: usize, cz: usize| {
            let i = (cz * 32 + cy) * 32 + cx;
            u32::from_le_bytes(payload[i * 4..i * 4 + 4].try_into().unwrap())
        };
        assert_eq!(at(10, 10, 10), KIND_WATER << 24);
        assert_eq!(at(5, 5, 5), KIND_SPLIT << 24);
        assert_eq!(at(0, 0, 0), KIND_DIRT << 24, "floor");
        assert_eq!(at(0, 0, 3), KIND_AIR << 24);
    }

    #[test]
    fn package_has_content_size_and_splits_long_text() {
        let world = World::new(WorldSize::new(256, 256, 64)).unwrap();
        let package = export(&world, &MapMetadata::default()).unwrap();
        assert_eq!(package.files[0].0, "header.txt");
        assert_eq!(package.files.len(), 1 + 4, "2 × 2 regions, one part each");
        let engine = base64::engine::general_purpose::STANDARD;
        let frame = engine.decode(&package.files[1].1).unwrap();
        let size = zstd::zstd_safe::get_frame_content_size(&frame).unwrap();
        assert_eq!(size, Some(64 * 64 * 32 * 4 + 4));
    }
}
