//! Block and chunk coordinates, and conversion to and from meters.

/// Edge length of one block, in meters.
///
/// Everything else in the simulation is expressed in meters; this is the only place that ties
/// meters to block indices.
pub const BLOCK_SIZE: f32 = 0.5;

/// Edge length of a chunk, in blocks.
pub const CHUNK_SIZE: i32 = 32;

/// Number of blocks in one chunk.
pub const CHUNK_VOLUME: usize = (CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE) as usize;

/// Integer position of a block. +Z is up.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct BlockPos {
    pub x: i32,
    pub y: i32,
    pub z: i32,
}

impl BlockPos {
    pub const fn new(x: i32, y: i32, z: i32) -> Self {
        Self { x, y, z }
    }

    /// The block containing a point given in meters.
    pub fn containing(point: [f32; 3]) -> Self {
        Self {
            x: (point[0] / BLOCK_SIZE).floor() as i32,
            y: (point[1] / BLOCK_SIZE).floor() as i32,
            z: (point[2] / BLOCK_SIZE).floor() as i32,
        }
    }

    /// The chunk this block belongs to.
    pub const fn chunk(self) -> ChunkPos {
        ChunkPos {
            x: self.x.div_euclid(CHUNK_SIZE),
            y: self.y.div_euclid(CHUNK_SIZE),
            z: self.z.div_euclid(CHUNK_SIZE),
        }
    }

    /// Index of this block inside its chunk, in `0..CHUNK_VOLUME`.
    pub const fn local_index(self) -> usize {
        let lx = self.x.rem_euclid(CHUNK_SIZE);
        let ly = self.y.rem_euclid(CHUNK_SIZE);
        let lz = self.z.rem_euclid(CHUNK_SIZE);
        (lx + ly * CHUNK_SIZE + lz * CHUNK_SIZE * CHUNK_SIZE) as usize
    }

    /// The minimum corner of this block, in meters.
    pub fn min_corner(self) -> [f32; 3] {
        [
            self.x as f32 * BLOCK_SIZE,
            self.y as f32 * BLOCK_SIZE,
            self.z as f32 * BLOCK_SIZE,
        ]
    }

    /// The six face neighbours.
    pub const fn neighbours(self) -> [BlockPos; 6] {
        let BlockPos { x, y, z } = self;
        [
            BlockPos::new(x + 1, y, z),
            BlockPos::new(x - 1, y, z),
            BlockPos::new(x, y + 1, z),
            BlockPos::new(x, y - 1, z),
            BlockPos::new(x, y, z + 1),
            BlockPos::new(x, y, z - 1),
        ]
    }
}

/// Integer position of a chunk (block position divided by [`CHUNK_SIZE`], rounded down).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct ChunkPos {
    pub x: i32,
    pub y: i32,
    pub z: i32,
}

impl ChunkPos {
    pub const fn new(x: i32, y: i32, z: i32) -> Self {
        Self { x, y, z }
    }

    /// The block at the minimum corner of this chunk.
    pub const fn min_block(self) -> BlockPos {
        BlockPos::new(
            self.x * CHUNK_SIZE,
            self.y * CHUNK_SIZE,
            self.z * CHUNK_SIZE,
        )
    }

    /// The block at `local_index` inside this chunk.
    pub const fn block_at(self, local_index: usize) -> BlockPos {
        let i = local_index as i32;
        let min = self.min_block();
        BlockPos::new(
            min.x + i % CHUNK_SIZE,
            min.y + (i / CHUNK_SIZE) % CHUNK_SIZE,
            min.z + i / (CHUNK_SIZE * CHUNK_SIZE),
        )
    }

    /// Center of the chunk in meters.
    pub fn center(self) -> [f32; 3] {
        let half = CHUNK_SIZE as f32 * BLOCK_SIZE * 0.5;
        let min = self.min_block().min_corner();
        [min[0] + half, min[1] + half, min[2] + half]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    #[test]
    fn block_occupies_half_meter_cube() {
        let pos = BlockPos::new(3, 4, 5);
        assert_eq!(pos.min_corner(), [1.5, 2.0, 2.5]);
        assert_eq!(BlockPos::containing([1.5, 2.0, 2.5]), pos);
        assert_eq!(BlockPos::containing([1.999, 2.499, 2.999]), pos);
        assert_eq!(
            BlockPos::containing([2.0, 2.0, 2.5]),
            BlockPos::new(4, 4, 5)
        );
    }

    #[test]
    fn block_to_chunk_mapping() {
        assert_eq!(BlockPos::new(70, 5, 33).chunk(), ChunkPos::new(2, 0, 1));
        assert_eq!(BlockPos::new(-1, 0, 0).chunk(), ChunkPos::new(-1, 0, 0));
    }

    #[test]
    fn local_index_round_trip() {
        let chunk = ChunkPos::new(2, 0, 1);
        for i in [0, 1, 31, 32, 1023, 1024, CHUNK_VOLUME - 1] {
            let pos = chunk.block_at(i);
            assert_eq!(pos.chunk(), chunk);
            assert_eq!(pos.local_index(), i);
        }
    }
}
