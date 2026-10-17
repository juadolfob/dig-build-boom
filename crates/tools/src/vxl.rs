//! Reading Ace of Spades `.vxl` maps and converting them into WebSpades worlds.
//!
//! A `.vxl` file is 512 × 512 columns (y outer, x inner), each a list of spans. A span header
//! is four bytes `[N, S, E, A]`: `N` is the span length in 4-byte words (0 for the last span),
//! voxels `S..=E` are the coloured top run, and `A` is where air starts in the *next* span's
//! header. Voxels between coloured runs are solid without a stored colour. Colours are BGRA. AoS
//! counts Z downward from 0 (top) to 63 (bottom, the water layer).

use webspades_sim::block::{Cell, Rgb};
use webspades_sim::chunk::{Chunk, DenseChunk};
use webspades_sim::coords::{CHUNK_SIZE, CHUNK_VOLUME, ChunkPos};
use webspades_sim::world::{FLOOR_LAYERS, World, WorldSize};

pub const VXL_SIZE: usize = 512;
pub const VXL_HEIGHT: usize = 64;

/// One source voxel.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Voxel {
    Air,
    /// Solid, stored without colour (hidden interior voxel).
    Hidden,
    Coloured(Rgb),
}

/// A decoded `.vxl` map: `512 × 512 × 64` voxels.
#[derive(Debug, Clone)]
pub struct VxlMap {
    /// Indexed by `(y * 512 + x) * 64 + z`, with AoS's downward z.
    voxels: Vec<Voxel>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum VxlError {
    Truncated {
        x: usize,
        y: usize,
    },
    BadSpan {
        x: usize,
        y: usize,
        why: &'static str,
    },
    TrailingData {
        bytes: usize,
    },
}

impl core::fmt::Display for VxlError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            VxlError::Truncated { x, y } => write!(
                f,
                "the file ends in the middle of column ({x}, {y}); it is truncated or not a 512 × 512 × 64 map"
            ),
            VxlError::BadSpan { x, y, why } => {
                write!(f, "invalid span in column ({x}, {y}): {why}")
            }
            VxlError::TrailingData { bytes } => write!(
                f,
                "{bytes} bytes left after 512 × 512 columns; only 512 × 512 × 64 maps are supported"
            ),
        }
    }
}

impl std::error::Error for VxlError {}

impl VxlMap {
    pub fn get(&self, x: usize, y: usize, z: usize) -> Voxel {
        self.voxels[(y * VXL_SIZE + x) * VXL_HEIGHT + z]
    }

    /// Decode a `.vxl` file.
    pub fn parse(bytes: &[u8]) -> Result<Self, VxlError> {
        let mut voxels = vec![Voxel::Hidden; VXL_SIZE * VXL_SIZE * VXL_HEIGHT];
        let mut at = 0usize;
        for y in 0..VXL_SIZE {
            for x in 0..VXL_SIZE {
                let column = &mut voxels[(y * VXL_SIZE + x) * VXL_HEIGHT..][..VXL_HEIGHT];
                at += parse_column(&bytes[at..], column).map_err(|e| match e {
                    ColumnError::Truncated => VxlError::Truncated { x, y },
                    ColumnError::Bad(why) => VxlError::BadSpan { x, y, why },
                })?;
            }
        }
        if at != bytes.len() {
            return Err(VxlError::TrailingData {
                bytes: bytes.len() - at,
            });
        }
        Ok(Self { voxels })
    }
}

enum ColumnError {
    Truncated,
    Bad(&'static str),
}

/// Decode one column into `out` (which starts all `Hidden`). Returns the bytes consumed.
fn parse_column(bytes: &[u8], out: &mut [Voxel]) -> Result<usize, ColumnError> {
    let byte = |i: usize| bytes.get(i).copied().ok_or(ColumnError::Truncated);
    let colour = |i: usize| -> Result<Rgb, ColumnError> {
        Ok(Rgb::new(byte(i + 2)?, byte(i + 1)?, byte(i)?))
    };
    let mut span = 0usize;
    let mut z = 0usize;
    loop {
        let n = byte(span)? as usize;
        let top_start = byte(span + 1)? as usize;
        let top_end = byte(span + 2)? as usize;
        if top_start > top_end + 1 || top_end >= VXL_HEIGHT || top_start < z {
            return Err(ColumnError::Bad(
                "coloured run out of order or out of range",
            ));
        }
        for v in &mut out[z..top_start] {
            *v = Voxel::Air;
        }
        let top_len = top_end + 1 - top_start;
        for (i, v) in out[top_start..=top_end.min(VXL_HEIGHT - 1)]
            .iter_mut()
            .enumerate()
            .take(top_len)
        {
            *v = Voxel::Coloured(colour(span + 4 + i * 4)?);
        }
        if n == 0 {
            return Ok(span + 4 * (top_len + 1));
        }
        if n < top_len + 1 {
            return Err(ColumnError::Bad("span shorter than its colours"));
        }
        let bottom_len = n - 1 - top_len;
        let next = span + n * 4;
        let air_start = byte(next + 3)? as usize;
        if air_start > VXL_HEIGHT || air_start < top_end + 1 + bottom_len {
            return Err(ColumnError::Bad("next span starts inside this one"));
        }
        let bottom_start = air_start - bottom_len;
        for i in 0..bottom_len {
            out[bottom_start + i] = Voxel::Coloured(colour(span + 4 + (top_len + i) * 4)?);
        }
        span = next;
        z = air_start;
    }
}

/// Options for [`import`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ImportOptions {
    /// Total water depth in meters, including the AoS water layer. At least 1.0, multiple of 0.5.
    pub water_depth_m: f32,
}

impl Default for ImportOptions {
    fn default() -> Self {
        Self { water_depth_m: 3.0 }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum ImportError {
    InvalidWaterDepth(f32),
}

impl core::fmt::Display for ImportError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            ImportError::InvalidWaterDepth(d) => write!(
                f,
                "water depth {d} m is invalid: it must be at least 1.0 m and a multiple of 0.5 m"
            ),
        }
    }
}

impl std::error::Error for ImportError {}

/// Where each source layer ends up in the WebSpades world.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Layout {
    /// Water layers in total, including the two from AoS z = 63.
    pub water_layers: i32,
    pub height: u32,
}

impl Layout {
    pub fn new(options: ImportOptions) -> Result<Self, ImportError> {
        let blocks = options.water_depth_m / webspades_sim::BLOCK_SIZE;
        let too_shallow = options.water_depth_m.is_nan() || options.water_depth_m < 1.0;
        if too_shallow || blocks.fract() != 0.0 {
            return Err(ImportError::InvalidWaterDepth(options.water_depth_m));
        }
        let water_layers = blocks as i32;
        let needed = FLOOR_LAYERS + water_layers + 2 * (VXL_HEIGHT as i32 - 1);
        let height = (needed as u32).div_ceil(CHUNK_SIZE as u32) * CHUNK_SIZE as u32;
        Ok(Self {
            water_layers,
            height,
        })
    }

    /// Highest water layer.
    pub fn water_level(self) -> i32 {
        FLOOR_LAYERS + self.water_layers - 1
    }

    /// The cell at WebSpades `z` for a source column `column` (AoS z order).
    fn cell(self, column: &[Voxel], z: i32) -> Cell {
        if z < FLOOR_LAYERS {
            return Cell::DIRT;
        }
        if z <= self.water_level() {
            return Cell::Water;
        }
        let from_land_bottom = (z - self.water_level() - 1) / 2;
        let source_z = VXL_HEIGHT as i32 - 2 - from_land_bottom;
        if source_z < 0 {
            return Cell::Air;
        }
        match column[source_z as usize] {
            Voxel::Air => Cell::Air,
            Voxel::Hidden => Cell::DIRT,
            Voxel::Coloured(c) => Cell::Solid(Some(c)),
        }
    }
}

/// Convert a decoded `.vxl` map into a WebSpades world (2 × 2 × 2 blocks per source voxel).
pub fn import(map: &VxlMap, options: ImportOptions) -> Result<World, ImportError> {
    let layout = Layout::new(options)?;
    let size = WorldSize::new((VXL_SIZE * 2) as u32, (VXL_SIZE * 2) as u32, layout.height);
    let mut world = World::new(size).expect("import dimensions are always valid");
    world
        .set_water_level(Some(layout.water_level()))
        .expect("water level is inside the world");

    let [cx, cy, cz] = size.chunks();
    for chunk_z in 0..cz as i32 {
        for chunk_y in 0..cy as i32 {
            for chunk_x in 0..cx as i32 {
                let pos = ChunkPos::new(chunk_x, chunk_y, chunk_z);
                let mut dense = DenseChunk::filled(Cell::Air);
                // Cells in increasing index order keep colour inserts at the end (cheap).
                for i in 0..CHUNK_VOLUME {
                    let b = pos.block_at(i);
                    let (sx, sy) = ((b.x / 2) as usize, (b.y / 2) as usize);
                    let column = &map.voxels[(sy * VXL_SIZE + sx) * VXL_HEIGHT..][..VXL_HEIGHT];
                    dense.set(i, layout.cell(column, b.z));
                }
                let mut chunk = Chunk::Dense(Box::new(dense));
                chunk.compact();
                world.set_chunk_raw(pos, chunk);
            }
        }
    }
    world.mark_loaded();
    Ok(world)
}

/// Builders for synthetic `.vxl` data in tests.
#[cfg(test)]
pub(crate) mod testdata {
    use super::*;

    /// A column with air above `top`, coloured voxels `top..=coloured_end`, and hidden solid below.
    pub fn simple_column(top: u8, coloured_end: u8, colour: Rgb) -> Vec<u8> {
        let mut out = vec![0, top, coloured_end, 0];
        for _ in top..=coloured_end {
            out.extend_from_slice(&[colour.b, colour.g, colour.r, 0x7F]);
        }
        out
    }

    /// A whole map where every column is `column`.
    pub fn uniform_map(column: &[u8]) -> Vec<u8> {
        column.repeat(VXL_SIZE * VXL_SIZE)
    }
}

#[cfg(test)]
mod tests {
    use super::testdata::*;
    use super::*;
    use webspades_sim::{Block, BlockPos};

    const GRASS: Rgb = Rgb::from_hex(0x3F8F2F);

    #[test]
    fn valid_classic_map() {
        let bytes = uniform_map(&simple_column(40, 41, GRASS));
        let map = VxlMap::parse(&bytes).unwrap();
        assert_eq!(map.get(0, 0, 39), Voxel::Air);
        assert_eq!(map.get(0, 0, 40), Voxel::Coloured(GRASS));
        assert_eq!(map.get(0, 0, 42), Voxel::Hidden);
        assert_eq!(map.get(511, 511, 63), Voxel::Hidden);
    }

    #[test]
    fn truncated_file() {
        let bytes = uniform_map(&simple_column(40, 41, GRASS));
        let cut = &bytes[..bytes.len() - 5];
        assert_eq!(
            VxlMap::parse(cut).unwrap_err(),
            VxlError::Truncated { x: 511, y: 511 }
        );
        assert!(
            VxlError::Truncated { x: 511, y: 511 }
                .to_string()
                .contains("(511, 511)")
        );
    }

    #[test]
    fn wrong_size_is_rejected() {
        let mut bytes = uniform_map(&simple_column(40, 41, GRASS));
        bytes.extend_from_slice(&simple_column(40, 41, GRASS));
        assert!(matches!(
            VxlMap::parse(&bytes).unwrap_err(),
            VxlError::TrailingData { .. }
        ));
    }

    #[test]
    fn multi_span_column_with_bottom_colours() {
        // Span 1: coloured 10..=10, then 1 bottom colour just above the next air start (30).
        // Span 2 (last): air 30..40, coloured 40..=40, hidden below.
        let red = Rgb::from_hex(0xFF0000);
        let blue = Rgb::from_hex(0x0000FF);
        let green = Rgb::from_hex(0x00FF00);
        let mut column = vec![3, 10, 10, 0];
        column.extend_from_slice(&[red.b, red.g, red.r, 0]);
        column.extend_from_slice(&[blue.b, blue.g, blue.r, 0]);
        column.extend_from_slice(&[0, 40, 40, 30]);
        column.extend_from_slice(&[green.b, green.g, green.r, 0]);
        let mut out = vec![Voxel::Hidden; VXL_HEIGHT];
        let used = match parse_column(&column, &mut out) {
            Ok(n) => n,
            Err(_) => panic!("column should parse"),
        };
        assert_eq!(used, column.len());
        assert_eq!(out[9], Voxel::Air);
        assert_eq!(out[10], Voxel::Coloured(red));
        assert_eq!(out[11], Voxel::Hidden);
        assert_eq!(out[29], Voxel::Coloured(blue));
        assert_eq!(out[30], Voxel::Air);
        assert_eq!(out[39], Voxel::Air);
        assert_eq!(out[40], Voxel::Coloured(green));
        assert_eq!(out[63], Voxel::Hidden);
    }

    fn imported(options: ImportOptions) -> World {
        let bytes = uniform_map(&simple_column(40, 41, GRASS));
        import(&VxlMap::parse(&bytes).unwrap(), options).unwrap()
    }

    #[test]
    fn default_layout() {
        let layout = Layout::new(ImportOptions::default()).unwrap();
        assert_eq!(layout.height, 160);
        assert_eq!(layout.water_level(), 7);

        let world = imported(ImportOptions::default());
        assert_eq!(world.size(), WorldSize::new(1024, 1024, 160));
        let at = |z| world.block(BlockPos::new(100, 100, z));
        assert!(at(0).is_solid() && at(1).is_solid());
        for z in 2..=7 {
            assert_eq!(at(z), Block::Water, "z = {z}");
        }
        // Source z = 62 → layers 8–9 (hidden voxel → dirt), source z = 40/41 grass at the top.
        assert!(at(8).is_solid() && at(9).is_solid());
        let grass_bottom = 8 + 2 * (62 - 41);
        assert_eq!(at(grass_bottom), Block::Solid(GRASS));
        assert_eq!(at(8 + 2 * (62 - 40) + 1), Block::Solid(GRASS));
        assert_eq!(at(8 + 2 * (62 - 39)), Block::Air);
        assert_eq!(world.water_level(), Some(7));
    }

    #[test]
    fn top_source_layer_lands_at_132() {
        let bytes = uniform_map(&simple_column(0, 0, GRASS));
        let world = import(&VxlMap::parse(&bytes).unwrap(), ImportOptions::default()).unwrap();
        let at = |z| world.block(BlockPos::new(0, 1, z));
        assert_eq!(at(132), Block::Solid(GRASS));
        assert_eq!(at(133), Block::Solid(GRASS));
        assert_eq!(at(134), Block::Air);
    }

    #[test]
    fn custom_water_depth() {
        let world = imported(ImportOptions { water_depth_m: 1.0 });
        let at = |z| world.block(BlockPos::new(3, 3, z));
        assert_eq!(at(2), Block::Water);
        assert_eq!(at(3), Block::Water);
        assert!(at(4).is_solid());
        assert_eq!(world.water_level(), Some(3));
    }

    #[test]
    fn invalid_water_depth() {
        for d in [0.5, 1.25, f32::NAN] {
            assert!(Layout::new(ImportOptions { water_depth_m: d }).is_err());
        }
    }

    #[test]
    fn one_source_voxel_becomes_eight_blocks() {
        let mut bytes = Vec::new();
        let red = Rgb::from_hex(0xAA0000);
        for y in 0..VXL_SIZE {
            for x in 0..VXL_SIZE {
                let c = if (x, y) == (10, 20) { red } else { GRASS };
                bytes.extend(simple_column(50, 50, c));
            }
        }
        let world = import(&VxlMap::parse(&bytes).unwrap(), ImportOptions::default()).unwrap();
        let z0 = 8 + 2 * (62 - 50);
        for (x, y, z) in [
            (20, 40, z0),
            (21, 41, z0 + 1),
            (20, 41, z0),
            (21, 40, z0 + 1),
        ] {
            assert_eq!(world.block(BlockPos::new(x, y, z)), Block::Solid(red));
        }
        assert_eq!(world.block(BlockPos::new(22, 40, z0)), Block::Solid(GRASS));
    }

    #[test]
    fn repeat_import_is_byte_identical() {
        use webspades_sim::map::MapFile;
        let bytes = uniform_map(&simple_column(40, 45, GRASS));
        let source = VxlMap::parse(&bytes).unwrap();
        let encode = || {
            let world = import(&source, ImportOptions::default()).unwrap();
            MapFile::from_world(&world, Default::default())
        };
        let (a, b) = (encode(), encode());
        assert_eq!(a.header.content_hash, b.header.content_hash);
        assert_eq!(a.to_bytes(), b.to_bytes());
    }

    #[test]
    fn buried_voxel_gets_dirt_colour() {
        let world = imported(ImportOptions::default());
        let deep = world.cell(BlockPos::new(5, 5, 20));
        assert_eq!(world.cell(BlockPos::new(5, 5, 48)), Cell::DIRT);
        assert_eq!(deep, Cell::DIRT);
        let a = world.block(BlockPos::new(5, 5, 10));
        let b = world.block(BlockPos::new(5, 5, 48));
        assert!(a.is_solid() && b.is_solid());
        assert_ne!(a, b);
    }
}
