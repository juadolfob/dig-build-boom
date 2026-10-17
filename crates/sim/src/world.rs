//! The voxel world: dimensions, block lookup, water level and edit rules.

use crate::block::{Block, Cell, Rgb};
use crate::chunk::Chunk;
use crate::coords::{BlockPos, CHUNK_SIZE, ChunkPos};

/// Number of indestructible floor layers at the bottom of every world (1.0 m).
pub const FLOOR_LAYERS: i32 = 2;

/// World size in blocks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct WorldSize {
    pub x: u32,
    pub y: u32,
    pub z: u32,
}

impl WorldSize {
    /// 1024 × 1024 × 128 blocks (512 m × 512 m × 64 m).
    pub const DEFAULT: WorldSize = WorldSize::new(1024, 1024, 128);

    pub const fn new(x: u32, y: u32, z: u32) -> Self {
        Self { x, y, z }
    }

    /// Size in chunks along each axis.
    pub const fn chunks(self) -> [u32; 3] {
        let c = CHUNK_SIZE as u32;
        [self.x / c, self.y / c, self.z / c]
    }

    pub const fn chunk_count(self) -> usize {
        let [x, y, z] = self.chunks();
        x as usize * y as usize * z as usize
    }

    pub fn validate(self) -> Result<(), WorldError> {
        for (axis, value) in [('X', self.x), ('Y', self.y), ('Z', self.z)] {
            if value == 0 || value % CHUNK_SIZE as u32 != 0 {
                return Err(WorldError::InvalidDimension { axis, value });
            }
        }
        Ok(())
    }

    pub const fn contains(self, pos: BlockPos) -> bool {
        pos.x >= 0
            && pos.y >= 0
            && pos.z >= 0
            && (pos.x as u32) < self.x
            && (pos.y as u32) < self.y
            && (pos.z as u32) < self.z
    }

    pub const fn contains_chunk(self, pos: ChunkPos) -> bool {
        let [x, y, z] = self.chunks();
        pos.x >= 0
            && pos.y >= 0
            && pos.z >= 0
            && (pos.x as u32) < x
            && (pos.y as u32) < y
            && (pos.z as u32) < z
    }
}

impl Default for WorldSize {
    fn default() -> Self {
        Self::DEFAULT
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WorldError {
    InvalidDimension { axis: char, value: u32 },
    InvalidWaterLevel(i32),
}

impl core::fmt::Display for WorldError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        match self {
            WorldError::InvalidDimension { axis, value } => write!(
                f,
                "world dimension {axis} = {value} blocks is not a positive multiple of {CHUNK_SIZE}"
            ),
            WorldError::InvalidWaterLevel(level) => {
                write!(f, "water level {level} is outside the world")
            }
        }
    }
}

impl std::error::Error for WorldError {}

/// Why a block edit was refused.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EditError {
    OutOfBounds,
    /// The bottom [`FLOOR_LAYERS`] can never change.
    Floor,
    /// Tried to place a block where a solid block already is.
    Occupied,
    /// Tried to remove a block that isn't solid.
    NotSolid,
}

impl core::fmt::Display for EditError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.write_str(match self {
            EditError::OutOfBounds => "position is outside the world",
            EditError::Floor => "the floor cannot be changed",
            EditError::Occupied => "a solid block is already there",
            EditError::NotSolid => "there is no solid block there",
        })
    }
}

impl std::error::Error for EditError {}

/// A world of blocks.
#[derive(Debug, Clone)]
pub struct World {
    size: WorldSize,
    /// Z index of the highest water layer, if the world has a water level.
    water_level: Option<i32>,
    chunks: Vec<Chunk>,
    /// Chunks changed since the world was created or loaded (for map caching).
    changed_since_load: Vec<bool>,
    /// Chunks changed since the last [`World::take_changed`] (for meshing and broadcasting).
    pending: Vec<ChunkPos>,
    pending_flag: Vec<bool>,
}

impl World {
    /// An empty world (air above an indestructible floor).
    pub fn new(size: WorldSize) -> Result<Self, WorldError> {
        size.validate()?;
        let count = size.chunk_count();
        let mut world = Self {
            size,
            water_level: None,
            chunks: vec![Chunk::default(); count],
            changed_since_load: vec![false; count],
            pending: Vec::new(),
            pending_flag: vec![false; count],
        };
        for x in 0..size.x as i32 {
            for y in 0..size.y as i32 {
                for z in 0..FLOOR_LAYERS {
                    world.set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
                }
            }
        }
        world.mark_loaded();
        Ok(world)
    }

    pub fn size(&self) -> WorldSize {
        self.size
    }

    pub fn water_level(&self) -> Option<i32> {
        self.water_level
    }

    pub fn set_water_level(&mut self, level: Option<i32>) -> Result<(), WorldError> {
        if let Some(l) = level
            && (l < 0 || l as u32 >= self.size.z)
        {
            return Err(WorldError::InvalidWaterLevel(l));
        }
        self.water_level = level;
        Ok(())
    }

    fn chunk_index(&self, pos: ChunkPos) -> usize {
        let [cx, cy, _] = self.size.chunks();
        (pos.z as usize * cy as usize + pos.y as usize) * cx as usize + pos.x as usize
    }

    /// The stored cell, with the out-of-bounds rules applied: air above the world, solid
    /// everywhere else outside it.
    pub fn cell(&self, pos: BlockPos) -> Cell {
        if self.size.contains(pos) {
            self.chunks[self.chunk_index(pos.chunk())].get(pos.local_index())
        } else if pos.z >= self.size.z as i32 && pos.x >= 0 && pos.y >= 0 {
            if (pos.x as u32) < self.size.x && (pos.y as u32) < self.size.y {
                Cell::Air
            } else {
                Cell::DIRT
            }
        } else {
            Cell::DIRT
        }
    }

    /// The block at `pos` as gameplay sees it.
    pub fn block(&self, pos: BlockPos) -> Block {
        self.cell(pos).resolve(pos, self.size.z)
    }

    pub fn is_solid(&self, pos: BlockPos) -> bool {
        self.cell(pos).is_solid()
    }

    pub fn chunk(&self, pos: ChunkPos) -> Option<&Chunk> {
        self.size
            .contains_chunk(pos)
            .then(|| &self.chunks[self.chunk_index(pos)])
    }

    /// All chunks with their positions, in storage order (x fastest, then y, then z).
    pub fn chunks(&self) -> impl Iterator<Item = (ChunkPos, &Chunk)> + '_ {
        let [cx, cy, _] = self.size.chunks();
        self.chunks.iter().enumerate().map(move |(i, c)| {
            let x = (i % cx as usize) as i32;
            let y = ((i / cx as usize) % cy as usize) as i32;
            let z = (i / (cx as usize * cy as usize)) as i32;
            (ChunkPos::new(x, y, z), c)
        })
    }

    /// Replace a whole chunk (used by map loading and streaming). Positions outside the world
    /// are ignored. Floor layers are forced back to solid.
    pub fn set_chunk_raw(&mut self, pos: ChunkPos, chunk: Chunk) {
        if !self.size.contains_chunk(pos) {
            return;
        }
        let index = self.chunk_index(pos);
        self.chunks[index] = chunk;
        if pos.z == 0 {
            let min = pos.min_block();
            for x in 0..CHUNK_SIZE {
                for y in 0..CHUNK_SIZE {
                    for z in 0..FLOOR_LAYERS {
                        let p = BlockPos::new(min.x + x, min.y + y, z);
                        if !self.cell(p).is_solid() {
                            self.chunks[index].set(p.local_index(), Cell::DIRT);
                        }
                    }
                }
            }
        }
        self.mark_changed(pos);
    }

    /// Set a cell without gameplay rules (used by importers and loaders). Ignores positions
    /// outside the world.
    pub fn set_cell_raw(&mut self, pos: BlockPos, cell: Cell) {
        if !self.size.contains(pos) {
            return;
        }
        let chunk = pos.chunk();
        let index = self.chunk_index(chunk);
        if self.chunks[index].set(pos.local_index(), cell) {
            self.mark_changed(chunk);
        }
    }

    fn mark_changed(&mut self, chunk: ChunkPos) {
        let index = self.chunk_index(chunk);
        self.changed_since_load[index] = true;
        if !self.pending_flag[index] {
            self.pending_flag[index] = true;
            self.pending.push(chunk);
        }
    }

    fn check_editable(&self, pos: BlockPos) -> Result<(), EditError> {
        if !self.size.contains(pos) {
            Err(EditError::OutOfBounds)
        } else if pos.z < FLOOR_LAYERS {
            Err(EditError::Floor)
        } else {
            Ok(())
        }
    }

    /// Place a solid block. Replaces air or water.
    pub fn place_block(&mut self, pos: BlockPos, colour: Rgb) -> Result<(), EditError> {
        self.check_editable(pos)?;
        if self.cell(pos).is_solid() {
            return Err(EditError::Occupied);
        }
        self.set_cell_raw(pos, Cell::Solid(Some(colour)));
        Ok(())
    }

    /// Remove a solid block. It becomes water if it is at or below the water level and touches
    /// water; otherwise air. Returns what it became.
    pub fn remove_block(&mut self, pos: BlockPos) -> Result<Block, EditError> {
        self.check_editable(pos)?;
        if !self.cell(pos).is_solid() {
            return Err(EditError::NotSolid);
        }
        let floods = self.water_level.is_some_and(|level| pos.z <= level)
            && pos
                .neighbours()
                .iter()
                .any(|n| self.cell(*n) == Cell::Water);
        let new = if floods { Cell::Water } else { Cell::Air };
        self.set_cell_raw(pos, new);
        Ok(new.resolve(pos, self.size.z))
    }

    /// Chunks changed since the last call, in the order they first changed.
    pub fn take_changed(&mut self) -> Vec<ChunkPos> {
        for pos in &self.pending {
            let index = self.chunk_index(*pos);
            self.pending_flag[index] = false;
        }
        core::mem::take(&mut self.pending)
    }

    /// Whether a chunk changed since the world was loaded.
    pub fn changed_since_load(&self, pos: ChunkPos) -> bool {
        self.size.contains_chunk(pos) && self.changed_since_load[self.chunk_index(pos)]
    }

    /// Treat the current state as freshly loaded: clears all change tracking.
    pub fn mark_loaded(&mut self) {
        self.changed_since_load.fill(false);
        self.pending.clear();
        self.pending_flag.fill(false);
    }

    /// Switch chunks whose blocks are all identical back to compact storage.
    pub fn compact(&mut self) {
        for chunk in &mut self.chunks {
            chunk.compact();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    fn small() -> World {
        World::new(WorldSize::new(64, 64, 64)).unwrap()
    }

    #[test]
    fn default_world_size() {
        assert_eq!(WorldSize::default(), WorldSize::new(1024, 1024, 128));
    }

    #[test]
    fn taller_world() {
        let size = WorldSize::new(1024, 1024, 160);
        assert!(size.validate().is_ok());
        assert_eq!(size.chunks(), [32, 32, 5]);
    }

    #[test]
    fn invalid_dimensions_are_rejected() {
        let err = World::new(WorldSize::new(1024, 1000, 128)).unwrap_err();
        assert_eq!(
            err,
            WorldError::InvalidDimension {
                axis: 'Y',
                value: 1000
            }
        );
        assert!(err.to_string().contains('Y'));
    }

    #[test]
    fn solid_block_keeps_its_colour() {
        let mut w = small();
        let pos = BlockPos::new(5, 5, 10);
        w.place_block(pos, Rgb::from_hex(0x7A5C3B)).unwrap();
        assert_eq!(w.block(pos), Block::Solid(Rgb::from_hex(0x7A5C3B)));
    }

    #[test]
    fn air_by_default() {
        assert_eq!(small().block(BlockPos::new(5, 5, 10)), Block::Air);
    }

    #[test]
    fn higher_index_is_higher() {
        let mut w = small();
        w.place_block(BlockPos::new(10, 10, 5), Rgb::default())
            .unwrap();
        w.place_block(BlockPos::new(10, 10, 6), Rgb::default())
            .unwrap();
        let below = BlockPos::new(10, 10, 5).min_corner();
        let above = BlockPos::new(10, 10, 6).min_corner();
        assert_eq!(above[2] - below[2], crate::coords::BLOCK_SIZE);
    }

    #[test]
    fn world_without_water_never_floods() {
        let mut w = small();
        let pos = BlockPos::new(5, 5, 8);
        w.place_block(pos, Rgb::default()).unwrap();
        w.set_cell_raw(BlockPos::new(5, 5, 9), Cell::Water);
        assert_eq!(w.remove_block(pos), Ok(Block::Air));
    }

    #[test]
    fn water_does_not_flow_into_a_new_pit() {
        let mut w = small();
        w.set_water_level(Some(5)).unwrap();
        // Lake at z = 3..=5 next to land at x = 10.
        for x in 0..10 {
            for z in 2..=5 {
                w.set_cell_raw(BlockPos::new(x, 0, z), Cell::Water);
            }
        }
        for z in 2..=8 {
            w.set_cell_raw(BlockPos::new(10, 0, z), Cell::DIRT);
            w.set_cell_raw(BlockPos::new(11, 0, z), Cell::DIRT);
        }
        // Pit above the water level next to the lake stays air.
        assert_eq!(w.remove_block(BlockPos::new(10, 0, 7)), Ok(Block::Air));
        // Nothing else changed.
        assert!(w.block(BlockPos::new(11, 0, 7)).is_solid());
    }

    #[test]
    fn digging_into_the_lake_bed() {
        let mut w = small();
        w.set_water_level(Some(5)).unwrap();
        w.set_cell_raw(BlockPos::new(3, 3, 4), Cell::DIRT);
        w.set_cell_raw(BlockPos::new(3, 3, 5), Cell::Water);
        assert_eq!(w.remove_block(BlockPos::new(3, 3, 4)), Ok(Block::Water));
    }

    #[test]
    fn sealed_underwater_pocket() {
        let mut w = small();
        w.set_water_level(Some(10)).unwrap();
        let pos = BlockPos::new(3, 3, 4);
        for n in pos.neighbours() {
            w.set_cell_raw(n, Cell::DIRT);
        }
        w.set_cell_raw(pos, Cell::DIRT);
        assert_eq!(w.remove_block(pos), Ok(Block::Air));
    }

    #[test]
    fn building_a_pier() {
        let mut w = small();
        let pos = BlockPos::new(3, 3, 4);
        w.set_cell_raw(pos, Cell::Water);
        w.place_block(pos, Rgb::from_hex(0x00FF00)).unwrap();
        assert_eq!(w.block(pos), Block::Solid(Rgb::from_hex(0x00FF00)));
    }

    #[test]
    fn out_of_bounds_reads() {
        let w = World::new(WorldSize::new(1024, 32, 128)).unwrap();
        assert!(w.block(BlockPos::new(5, 5, -1)).is_solid());
        assert_eq!(w.block(BlockPos::new(5, 5, 128)), Block::Air);
        assert!(w.block(BlockPos::new(1024, 5, 40)).is_solid());
        assert!(w.block(BlockPos::new(-1, 5, 40)).is_solid());
        assert!(w.block(BlockPos::new(5, 32, 200)).is_solid());
    }

    #[test]
    fn floor_is_solid_and_indestructible() {
        let mut w = small();
        assert!(w.block(BlockPos::new(63, 63, 0)).is_solid());
        assert!(w.block(BlockPos::new(63, 63, 1)).is_solid());
        assert_eq!(
            w.remove_block(BlockPos::new(10, 10, 1)),
            Err(EditError::Floor)
        );
        assert_eq!(
            w.place_block(BlockPos::new(10, 10, 0), Rgb::default()),
            Err(EditError::Floor)
        );
        assert!(w.block(BlockPos::new(10, 10, 1)).is_solid());
    }

    #[test]
    fn placing_marks_chunk_changed() {
        let mut w = small();
        let pos = BlockPos::new(40, 5, 10);
        w.place_block(pos, Rgb::default()).unwrap();
        assert_eq!(w.take_changed(), vec![pos.chunk()]);
        assert!(w.changed_since_load(pos.chunk()));
        assert!(w.take_changed().is_empty());
    }

    #[test]
    fn edit_outside_the_world() {
        let mut w = small();
        assert_eq!(
            w.place_block(BlockPos::new(2000, 0, 10), Rgb::default()),
            Err(EditError::OutOfBounds)
        );
        assert_eq!(
            w.remove_block(BlockPos::new(2000, 0, 10)),
            Err(EditError::OutOfBounds)
        );
        assert!(w.take_changed().is_empty());
    }

    #[test]
    fn edit_changes_only_that_block() {
        let mut w = small();
        let pos = BlockPos::new(20, 20, 20);
        w.place_block(pos, Rgb::default()).unwrap();
        for n in pos.neighbours() {
            assert_eq!(w.block(n), Block::Air);
        }
        assert_eq!(w.place_block(pos, Rgb::default()), Err(EditError::Occupied));
        assert_eq!(
            w.remove_block(BlockPos::new(20, 20, 30)),
            Err(EditError::NotSolid)
        );
    }
}
