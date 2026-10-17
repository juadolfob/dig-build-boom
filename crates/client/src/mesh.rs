//! Greedy meshing of one chunk into opaque and water triangles.
//!
//! Input is a [`Neighbourhood`]: the chunk plus a one-block border, with colours already resolved,
//! so meshing needs no access to the world and can run in a Web Worker.

use bytemuck::{Pod, Zeroable};
use webspades_sim::coords::{CHUNK_SIZE, ChunkPos};
use webspades_sim::{Block, BlockPos, World};

const N: usize = CHUNK_SIZE as usize;
/// Edge of the neighbourhood (chunk + 1 block on each side).
pub const SIDE: usize = N + 2;

/// Packed cell: `0` air, `1 << 24 | rgb` solid, `2 << 24` water.
pub type Packed = u32;
const SOLID: u32 = 1 << 24;
const WATER: u32 = 2 << 24;

/// A chunk and its one-block border, `SIDE³` packed cells indexed `x + y·SIDE + z·SIDE²`
/// with local coordinates offset by one (so `-1..=32` maps to `0..=33`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Neighbourhood {
    pub chunk: ChunkPos,
    pub cells: Vec<Packed>,
}

impl Neighbourhood {
    pub fn gather(world: &World, chunk: ChunkPos) -> Self {
        Self::gather_damaged(world, chunk, |_| 0)
    }

    /// Like [`Neighbourhood::gather`], darkening damaged blocks by up to 60%. `damage` gives a
    /// block's damage, 0-100.
    pub fn gather_damaged(world: &World, chunk: ChunkPos, damage: impl Fn(BlockPos) -> u8) -> Self {
        let min = chunk.min_block();
        let mut cells = Vec::with_capacity(SIDE * SIDE * SIDE);
        for z in -1..=N as i32 {
            for y in -1..=N as i32 {
                for x in -1..=N as i32 {
                    let pos = BlockPos::new(min.x + x, min.y + y, min.z + z);
                    cells.push(match world.block(pos) {
                        Block::Air => 0,
                        Block::Water => WATER,
                        Block::Solid(c) => SOLID | darken(c.to_hex(), damage(pos)),
                    });
                }
            }
        }
        Self { chunk, cells }
    }

    /// Serialise for sending to a worker: chunk position then cells, little endian.
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(12 + self.cells.len() * 4);
        for v in [self.chunk.x, self.chunk.y, self.chunk.z] {
            out.extend_from_slice(&v.to_le_bytes());
        }
        out.extend_from_slice(bytemuck::cast_slice(&self.cells));
        out
    }

    pub fn from_bytes(bytes: &[u8]) -> Option<Self> {
        if bytes.len() != 12 + SIDE * SIDE * SIDE * 4 {
            return None;
        }
        let int = |i: usize| i32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        let cells = bytes[12..]
            .as_chunks::<4>()
            .0
            .iter()
            .map(|c| u32::from_le_bytes(*c))
            .collect();
        Some(Self {
            chunk: ChunkPos::new(int(0), int(4), int(8)),
            cells,
        })
    }

    fn get(&self, x: i32, y: i32, z: i32) -> Packed {
        let (x, y, z) = ((x + 1) as usize, (y + 1) as usize, (z + 1) as usize);
        self.cells[x + y * SIDE + z * SIDE * SIDE]
    }
}

/// Darken an RGB colour by up to 60% for blocks at full damage.
fn darken(rgb: u32, damage: u8) -> u32 {
    if damage == 0 {
        return rgb;
    }
    let keep = 1.0 - 0.6 * (damage.min(100) as f32 / 100.0);
    let ch = |shift: u32| ((((rgb >> shift) & 0xFF) as f32 * keep) as u32) << shift;
    ch(16) | ch(8) | ch(0)
}

/// One vertex: local position (0..=32) plus face index, and RGBA colour.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Pod, Zeroable)]
pub struct Vertex {
    pub pos: [u8; 4],
    pub colour: [u8; 4],
}

/// Triangles for one chunk.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ChunkMesh {
    pub opaque: Vec<Vertex>,
    pub opaque_indices: Vec<u32>,
    pub water: Vec<Vertex>,
    pub water_indices: Vec<u32>,
}

impl ChunkMesh {
    pub fn is_empty(&self) -> bool {
        self.opaque_indices.is_empty() && self.water_indices.is_empty()
    }

    /// Serialise for sending back from a worker.
    pub fn to_bytes(&self) -> Vec<u8> {
        let mut out = Vec::new();
        for (verts, idx) in [
            (&self.opaque, &self.opaque_indices),
            (&self.water, &self.water_indices),
        ] {
            out.extend_from_slice(&(verts.len() as u32).to_le_bytes());
            out.extend_from_slice(&(idx.len() as u32).to_le_bytes());
            out.extend_from_slice(bytemuck::cast_slice(verts));
            out.extend_from_slice(bytemuck::cast_slice(idx));
        }
        out
    }

    pub fn from_bytes(mut bytes: &[u8]) -> Option<Self> {
        let mut take = |n: usize| -> Option<&[u8]> {
            let (head, rest) = (bytes.get(..n)?, bytes.get(n..)?);
            bytes = rest;
            Some(head)
        };
        let mut parts = Vec::new();
        for _ in 0..2 {
            let nv = u32::from_le_bytes(take(4)?.try_into().ok()?) as usize;
            let ni = u32::from_le_bytes(take(4)?.try_into().ok()?) as usize;
            let verts: Vec<Vertex> = bytemuck::pod_collect_to_vec(take(nv * 8)?);
            let idx: Vec<u32> = bytemuck::pod_collect_to_vec(take(ni * 4)?);
            parts.push((verts, idx));
        }
        let (water, water_indices) = parts.pop()?;
        let (opaque, opaque_indices) = parts.pop()?;
        Some(Self {
            opaque,
            opaque_indices,
            water,
            water_indices,
        })
    }
}

/// Face directions: +X, −X, +Y, −Y, +Z (top), −Z (bottom). Matches the shader's shading table.
const FACES: [([i32; 3], usize); 6] = [
    ([1, 0, 0], 0),
    ([-1, 0, 0], 0),
    ([0, 1, 0], 1),
    ([0, -1, 0], 1),
    ([0, 0, 1], 2),
    ([0, 0, -1], 2),
];

/// Build the mesh for a neighbourhood.
pub fn mesh(n: &Neighbourhood) -> ChunkMesh {
    let mut out = ChunkMesh::default();
    for (face, (dir, axis)) in FACES.iter().enumerate() {
        let (u, v) = ((axis + 1) % 3, (axis + 2) % 3);
        let mut mask = [0u32; N * N];
        for d in 0..N {
            // Fill the mask for this slice: the face's colour key, or 0 for no face.
            for j in 0..N {
                for i in 0..N {
                    let mut p = [0i32; 3];
                    p[*axis] = d as i32;
                    p[u] = i as i32;
                    p[v] = j as i32;
                    let here = n.get(p[0], p[1], p[2]);
                    let there = n.get(p[0] + dir[0], p[1] + dir[1], p[2] + dir[2]);
                    mask[i + j * N] = face_key(here, there);
                }
            }
            greedy(&mut mask, |i, j, w, h, key| {
                let mut base = [0u8; 3];
                base[*axis] = (d as i32 + (dir[*axis] > 0) as i32) as u8;
                base[u] = i as u8;
                base[v] = j as u8;
                let (verts, idx) = if key & WATER != 0 {
                    (&mut out.water, &mut out.water_indices)
                } else {
                    (&mut out.opaque, &mut out.opaque_indices)
                };
                emit_quad(
                    verts,
                    idx,
                    base,
                    u,
                    v,
                    w as u8,
                    h as u8,
                    face as u8,
                    key,
                    dir[*axis] > 0,
                );
            });
        }
    }
    out
}

/// Whether a face shows between `here` and its neighbour, and with what key.
fn face_key(here: Packed, there: Packed) -> u32 {
    let kind = |c: Packed| c >> 24;
    match (kind(here), kind(there)) {
        // Solid faces show against air and water.
        (1, 0) | (1, 2) => here,
        // Water faces show only against air (the surface and open sides).
        (2, 0) => WATER,
        _ => 0,
    }
}

/// Merge equal non-zero mask cells into rectangles, clearing them as they are emitted.
fn greedy(mask: &mut [u32; N * N], mut emit: impl FnMut(usize, usize, usize, usize, u32)) {
    for j in 0..N {
        let mut i = 0;
        while i < N {
            let key = mask[i + j * N];
            if key == 0 {
                i += 1;
                continue;
            }
            let mut w = 1;
            while i + w < N && mask[i + w + j * N] == key {
                w += 1;
            }
            let mut h = 1;
            'grow: while j + h < N {
                for k in 0..w {
                    if mask[i + k + (j + h) * N] != key {
                        break 'grow;
                    }
                }
                h += 1;
            }
            for jj in 0..h {
                for ii in 0..w {
                    mask[i + ii + (j + jj) * N] = 0;
                }
            }
            emit(i, j, w, h, key);
            i += w;
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn emit_quad(
    verts: &mut Vec<Vertex>,
    idx: &mut Vec<u32>,
    base: [u8; 3],
    u: usize,
    v: usize,
    w: u8,
    h: u8,
    face: u8,
    key: u32,
    positive: bool,
) {
    let colour = if key & WATER != 0 {
        [255, 255, 255, 255]
    } else {
        [(key >> 16) as u8, (key >> 8) as u8, key as u8, 255]
    };
    // The alpha byte records which way this corner points along the quad's u and v axes, so the
    // shader can push it outward a hair and close T-junction cracks between merged quads.
    let corner = |du: u8, dv: u8| {
        let mut p = base;
        p[u] += du;
        p[v] += dv;
        let outward = (du > 0) as u8 | ((dv > 0) as u8) << 1;
        Vertex {
            pos: [p[0], p[1], p[2], face],
            colour: [colour[0], colour[1], colour[2], outward],
        }
    };
    let start = verts.len() as u32;
    verts.extend([corner(0, 0), corner(w, 0), corner(w, h), corner(0, h)]);
    // Counter-clockwise when seen from outside the block.
    if positive {
        idx.extend([0, 1, 2, 0, 2, 3].map(|i| start + i));
    } else {
        idx.extend([0, 2, 1, 0, 3, 2].map(|i| start + i));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use webspades_sim::block::Cell;
    use webspades_sim::{Rgb, WorldSize};

    fn world() -> World {
        World::new(WorldSize::new(64, 64, 64)).unwrap()
    }

    #[test]
    fn single_block_has_six_faces() {
        let mut w = world();
        w.place_block(BlockPos::new(5, 5, 10), Rgb::from_hex(0x112233))
            .unwrap();
        let m = mesh(&Neighbourhood::gather(&w, ChunkPos::new(0, 0, 0)));
        // Six faces of the block plus the floor's top faces, which merge into one quad.
        let block_quads = m
            .opaque
            .chunks(4)
            .filter(|q| q[0].colour[..3] == [0x11, 0x22, 0x33])
            .count();
        assert_eq!(block_quads, 6);
        assert_eq!(m.opaque_indices.len(), m.opaque.len() / 4 * 6);
        assert!(m.water.is_empty());
    }

    #[test]
    fn flat_slab_of_one_colour_merges_into_few_quads() {
        let mut w = world();
        for x in 0..32 {
            for y in 0..32 {
                w.place_block(BlockPos::new(x, y, 5), Rgb::from_hex(0x00FF00))
                    .unwrap();
            }
        }
        let m = mesh(&Neighbourhood::gather(&w, ChunkPos::new(0, 0, 0)));
        let green = m
            .opaque
            .chunks(4)
            .filter(|q| q[0].colour[..3] == [0, 255, 0])
            .count();
        // Top and bottom are one quad each, plus the +X and +Y sides (air beyond). The −X and −Y
        // sides touch the world edge, which counts as solid, so they are hidden.
        assert_eq!(green, 4);
    }

    #[test]
    fn hidden_faces_are_skipped() {
        let mut w = world();
        let red = Rgb::from_hex(0xFF0000);
        w.place_block(BlockPos::new(5, 5, 10), red).unwrap();
        w.place_block(BlockPos::new(6, 5, 10), red).unwrap();
        let m = mesh(&Neighbourhood::gather(&w, ChunkPos::new(0, 0, 0)));
        let red_quads = m
            .opaque
            .chunks(4)
            .filter(|q| q[0].colour[..3] == [255, 0, 0])
            .count();
        // Two touching same-coloured blocks form a 2×1×1 box: 6 merged faces.
        assert_eq!(red_quads, 6);
    }

    #[test]
    fn water_surface_only_against_air() {
        let mut w = world();
        for x in 0..32 {
            for y in 0..32 {
                for z in 2..6 {
                    w.set_cell_raw(BlockPos::new(x, y, z), Cell::Water);
                }
            }
        }
        let m = mesh(&Neighbourhood::gather(&w, ChunkPos::new(0, 0, 0)));
        // Top surface (one quad) plus the four chunk-border sides facing air outside.
        let tops = m.water.chunks(4).filter(|q| q[0].pos[3] == 4).count();
        assert_eq!(tops, 1);
        assert!(
            m.water.chunks(4).all(|q| q[0].pos[3] != 5),
            "no bottom faces against the floor"
        );
    }

    #[test]
    fn damaged_blocks_are_darker() {
        let mut w = world();
        let pos = BlockPos::new(5, 5, 10);
        w.place_block(pos, Rgb::from_hex(0xC8C8C8)).unwrap();
        let n = Neighbourhood::gather_damaged(&w, ChunkPos::new(0, 0, 0), |p| {
            if p == pos { 50 } else { 0 }
        });
        let m = mesh(&n);
        let top = m
            .opaque
            .chunks(4)
            .find(|q| q[0].pos[3] == 4 && q[0].pos[2] == 11)
            .expect("top face of the block");
        assert!(top[0].colour[0] < 0xC8, "{:?}", top[0].colour);
        assert_eq!(darken(0xC8C8C8, 0), 0xC8C8C8);
    }

    #[test]
    fn worker_round_trips() {
        let mut w = world();
        w.place_block(BlockPos::new(1, 2, 3), Rgb::from_hex(0xABCDEF))
            .unwrap();
        let n = Neighbourhood::gather(&w, ChunkPos::new(0, 0, 0));
        assert_eq!(Neighbourhood::from_bytes(&n.to_bytes()), Some(n.clone()));
        let m = mesh(&n);
        assert_eq!(ChunkMesh::from_bytes(&m.to_bytes()), Some(m));
    }
}
