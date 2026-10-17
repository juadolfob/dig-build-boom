//! What a single block can contain.

use crate::coords::BlockPos;

/// A 24-bit RGB colour.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Default)]
pub struct Rgb {
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

impl Rgb {
    pub const fn new(r: u8, g: u8, b: u8) -> Self {
        Self { r, g, b }
    }

    /// From `0xRRGGBB`.
    pub const fn from_hex(hex: u32) -> Self {
        Self::new((hex >> 16) as u8, (hex >> 8) as u8, hex as u8)
    }

    pub const fn to_hex(self) -> u32 {
        ((self.r as u32) << 16) | ((self.g as u32) << 8) | self.b as u32
    }
}

/// A block as seen by gameplay: air, solid with a colour, or water.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Block {
    Air,
    Solid(Rgb),
    Water,
}

impl Block {
    pub const fn is_solid(self) -> bool {
        matches!(self, Block::Solid(_))
    }

    pub const fn is_water(self) -> bool {
        matches!(self, Block::Water)
    }
}

/// A block as stored. Solid blocks without a stored colour are "dirt" whose colour is derived
/// from their position (see [`dirt_colour`]), so buried blocks cost no colour storage.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum Cell {
    #[default]
    Air,
    Water,
    Solid(Option<Rgb>),
}

impl Cell {
    pub const DIRT: Cell = Cell::Solid(None);

    /// Two-bit kind used by dense chunk storage.
    pub(crate) const fn kind(self) -> u8 {
        match self {
            Cell::Air => 0,
            Cell::Solid(_) => 1,
            Cell::Water => 2,
        }
    }

    pub const fn is_solid(self) -> bool {
        matches!(self, Cell::Solid(_))
    }

    /// Resolve to a gameplay block at `pos` in a world `world_height` blocks tall.
    pub fn resolve(self, pos: BlockPos, world_height: u32) -> Block {
        match self {
            Cell::Air => Block::Air,
            Cell::Water => Block::Water,
            Cell::Solid(Some(c)) => Block::Solid(c),
            Cell::Solid(None) => Block::Solid(dirt_colour(pos, world_height)),
        }
    }
}

/// Dirt colours from the surface (index 0) down to bedrock, one entry per 8 m of depth.
const DIRT_GRADIENT: [Rgb; 9] = [
    Rgb::from_hex(0x6B4F2E),
    Rgb::from_hex(0x654829),
    Rgb::from_hex(0x5E4226),
    Rgb::from_hex(0x573D24),
    Rgb::from_hex(0x4F3822),
    Rgb::from_hex(0x473422),
    Rgb::from_hex(0x403024),
    Rgb::from_hex(0x3A2D26),
    Rgb::from_hex(0x352B28),
];

/// Blocks per gradient step (8 m).
const DIRT_STEP: i32 = 16;

/// Colour of a solid block that has no stored colour: an earthy gradient that darkens with depth
/// below the top of the world, with a little deterministic per-block noise so dug walls look
/// textured. Same position always gives the same colour.
pub fn dirt_colour(pos: BlockPos, world_height: u32) -> Rgb {
    let depth = (world_height as i32 - 1 - pos.z).max(0);
    let slice = ((depth / DIRT_STEP) as usize).min(DIRT_GRADIENT.len() - 2);
    let t = depth % DIRT_STEP;
    let (a, b) = (DIRT_GRADIENT[slice], DIRT_GRADIENT[slice + 1]);
    let lerp = |x: u8, y: u8| x as i32 + (y as i32 - x as i32) * t / DIRT_STEP;

    let h = noise_hash(pos);
    let n = |shift: u32| ((h >> shift) & 7) as i32;
    let chan = |base: i32, noise: i32| (base + noise).clamp(0, 255) as u8;
    Rgb::new(
        chan(lerp(a.r, b.r), n(0)),
        chan(lerp(a.g, b.g), n(3)),
        chan(lerp(a.b, b.b), n(6)),
    )
}

/// Small, stable integer hash of a block position.
fn noise_hash(pos: BlockPos) -> u32 {
    let mut h = (pos.x as u32).wrapping_mul(0x9E37_79B1)
        ^ (pos.y as u32).wrapping_mul(0x85EB_CA77)
        ^ (pos.z as u32).wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    #[test]
    fn hex_round_trip() {
        assert_eq!(Rgb::from_hex(0x7A5C3B), Rgb::new(0x7A, 0x5C, 0x3B));
        assert_eq!(Rgb::from_hex(0x7A5C3B).to_hex(), 0x7A5C3B);
    }

    #[test]
    fn dirt_is_deterministic_and_varies_with_depth() {
        let p = BlockPos::new(10, 20, 100);
        assert_eq!(dirt_colour(p, 160), dirt_colour(p, 160));
        let shallow = dirt_colour(BlockPos::new(0, 0, 150), 160);
        let deep = dirt_colour(BlockPos::new(0, 0, 10), 160);
        assert_ne!(shallow, deep);
    }
}
