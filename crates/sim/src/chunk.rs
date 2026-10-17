//! 32³ block chunks, stored either as one repeated cell or densely.

use crate::block::{Cell, Rgb};
use crate::coords::CHUNK_VOLUME;

/// One chunk of 32 × 32 × 32 blocks.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Chunk {
    /// Every block is the same cell (all air, all water, or all one solid).
    Uniform(Cell),
    Dense(Box<DenseChunk>),
}

impl Default for Chunk {
    fn default() -> Self {
        Chunk::Uniform(Cell::Air)
    }
}

impl Chunk {
    pub fn get(&self, index: usize) -> Cell {
        match self {
            Chunk::Uniform(cell) => *cell,
            Chunk::Dense(dense) => dense.get(index),
        }
    }

    /// Set one cell, switching to dense storage when needed. Returns whether anything changed.
    pub fn set(&mut self, index: usize, cell: Cell) -> bool {
        match self {
            Chunk::Uniform(current) if *current == cell => false,
            Chunk::Uniform(current) => {
                let mut dense = DenseChunk::filled(*current);
                dense.set(index, cell);
                *self = Chunk::Dense(Box::new(dense));
                true
            }
            Chunk::Dense(dense) => dense.set(index, cell),
        }
    }

    /// Switch back to uniform storage if every cell is identical.
    pub fn compact(&mut self) {
        if let Chunk::Dense(dense) = self
            && let Some(cell) = dense.uniform_cell()
        {
            *self = Chunk::Uniform(cell);
        }
    }

    pub fn is_all_air(&self) -> bool {
        match self {
            Chunk::Uniform(cell) => *cell == Cell::Air,
            Chunk::Dense(dense) => dense.uniform_cell() == Some(Cell::Air),
        }
    }

    /// Approximate heap memory used by this chunk, in bytes.
    pub fn heap_bytes(&self) -> usize {
        match self {
            Chunk::Uniform(_) => 0,
            Chunk::Dense(dense) => {
                core::mem::size_of::<DenseChunk>()
                    + CHUNK_VOLUME / 4
                    + dense.colours.capacity() * core::mem::size_of::<(u16, Rgb)>()
            }
        }
    }

    /// Every cell in index order.
    pub fn cells(&self) -> impl Iterator<Item = Cell> + '_ {
        (0..CHUNK_VOLUME).map(move |i| self.get(i))
    }
}

/// Dense storage: 2 bits of kind (air / solid / water) per block, plus colours only for solid
/// blocks that have one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DenseChunk {
    kinds: Box<[u8; CHUNK_VOLUME / 4]>,
    /// Sorted by block index.
    colours: Vec<(u16, Rgb)>,
}

impl DenseChunk {
    pub fn filled(cell: Cell) -> Self {
        let k = cell.kind();
        let byte = k | (k << 2) | (k << 4) | (k << 6);
        let colours = match cell {
            Cell::Solid(Some(c)) => (0..CHUNK_VOLUME as u16).map(|i| (i, c)).collect(),
            _ => Vec::new(),
        };
        Self {
            kinds: Box::new([byte; CHUNK_VOLUME / 4]),
            colours,
        }
    }

    fn kind(&self, index: usize) -> u8 {
        (self.kinds[index / 4] >> ((index % 4) * 2)) & 0b11
    }

    fn set_kind(&mut self, index: usize, kind: u8) {
        let shift = (index % 4) * 2;
        let byte = &mut self.kinds[index / 4];
        *byte = (*byte & !(0b11 << shift)) | (kind << shift);
    }

    fn colour(&self, index: usize) -> Option<Rgb> {
        self.colours
            .binary_search_by_key(&(index as u16), |(i, _)| *i)
            .ok()
            .map(|at| self.colours[at].1)
    }

    pub fn get(&self, index: usize) -> Cell {
        match self.kind(index) {
            0 => Cell::Air,
            1 => Cell::Solid(self.colour(index)),
            _ => Cell::Water,
        }
    }

    pub fn set(&mut self, index: usize, cell: Cell) -> bool {
        if self.get(index) == cell {
            return false;
        }
        self.set_kind(index, cell.kind());
        let key = index as u16;
        let found = self.colours.binary_search_by_key(&key, |(i, _)| *i);
        match (cell, found) {
            (Cell::Solid(Some(c)), Ok(at)) => self.colours[at].1 = c,
            (Cell::Solid(Some(c)), Err(at)) => self.colours.insert(at, (key, c)),
            (_, Ok(at)) => {
                self.colours.remove(at);
            }
            (_, Err(_)) => {}
        }
        true
    }

    /// The cell every block shares, if they all share one.
    pub fn uniform_cell(&self) -> Option<Cell> {
        let first = self.get(0);
        let byte = self.kinds[0];
        if self.kinds.iter().any(|b| *b != byte) {
            return None;
        }
        match first {
            Cell::Solid(Some(c)) => (self.colours.len() == CHUNK_VOLUME
                && self.colours.iter().all(|(_, x)| *x == c))
            .then_some(first),
            Cell::Solid(None) => self.colours.is_empty().then_some(first),
            other => Some(other),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    #[test]
    fn uniform_becomes_dense_and_back() {
        let mut chunk = Chunk::default();
        let red = Cell::Solid(Some(Rgb::from_hex(0xFF0000)));
        assert!(chunk.set(5, red));
        assert_eq!(chunk.get(5), red);
        assert_eq!(chunk.get(6), Cell::Air);
        assert!(matches!(chunk, Chunk::Dense(_)));
        assert!(chunk.set(5, Cell::Air));
        chunk.compact();
        assert_eq!(chunk, Chunk::Uniform(Cell::Air));
    }

    #[test]
    fn colours_stay_sorted_and_removed() {
        let mut dense = DenseChunk::filled(Cell::Air);
        for i in [900, 3, 77, 3] {
            dense.set(i, Cell::Solid(Some(Rgb::new(i as u8, 0, 0))));
        }
        assert_eq!(dense.colours.len(), 3);
        assert!(dense.colours.windows(2).all(|w| w[0].0 < w[1].0));
        dense.set(77, Cell::Water);
        assert_eq!(dense.get(77), Cell::Water);
        assert_eq!(dense.colours.len(), 2);
        dense.set(3, Cell::DIRT);
        assert_eq!(dense.get(3), Cell::DIRT);
        assert_eq!(dense.colours.len(), 1);
    }

    #[test]
    fn filled_solid_colour_is_uniform() {
        let cell = Cell::Solid(Some(Rgb::from_hex(0x123456)));
        let dense = DenseChunk::filled(cell);
        assert_eq!(dense.uniform_cell(), Some(cell));
        assert_eq!(dense.get(CHUNK_VOLUME - 1), cell);
    }
}
