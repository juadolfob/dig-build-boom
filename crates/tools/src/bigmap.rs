//! A generated 2 km test map (2048 m × 2048 m × 64 m), free to ship (CC0), for region
//! streaming, the minimap and long walks (see the `support-large-maps` change):
//! - rolling hills up to 25 m, lakes where the ground reaches the floor (the sea, as in AoS),
//!   rock on steep slopes and snow on the highest tops;
//! - a road grid every 256 m (6 m wide), raised to 3 m over low ground, with bridges and
//!   pillars over the sea;
//! - a hollow stone tower (8 m × 8 m × 24 m) at every road crossing;
//! - Blue spawn pads in the west, Green in the east.
//!
//! The world is far too big to build block by block, so the map is described per 1 m column
//! as a few vertical segments and written straight into package chunks of 1 m cells. Nothing
//! here needs 0.5 m detail, so no cell is split.

use webspades_sim::map::{Area, MapMetadata, TeamSpawn};

use crate::roblox::{self, AIR, ChunkCells, DIRT, PackageInfo, TopMap, WATER, WATER_COLOUR, solid};
use webspades_sim::world::FLOOR_LAYERS;

/// Map size in metres (1 m cells).
pub const SIZE_XY: i32 = 2048;
pub const SIZE_Z: i32 = 64;
/// The sea is the floor: ground at this height (m) is open water.
pub const SEA: i32 = FLOOR_LAYERS / 2;
/// Road height over low ground, metres.
pub const ROAD_MIN: i32 = SEA + 2;
pub const ROAD_SPACING: i32 = 256;
pub const ROAD_OFFSET: i32 = 128;
pub const ROAD_HALF: i32 = 3;
pub const TOWER_HALF: i32 = 4;
pub const TOWER_HEIGHT: i32 = 24;
/// Spawn pad centres (metres) and their ground height.
pub const SPAWNS: [(i32, i32); 2] = [(128, 1024), (1920, 1024)];
pub const SPAWN_GROUND: i32 = 9;

const GRASS: [u32; 3] = [0x4E8A3A, 0x5C9440, 0x6A9A48];
const SAND: u32 = 0xC2B280;
const SOIL: u32 = 0x7A5C3B;
const ROCK: u32 = 0x8A8A8A;
const ROCK_SIDE: u32 = 0x7A7A7A;
const SNOW: u32 = 0xE8ECF0;
const ROAD: u32 = 0x7A7466;
const ROAD_EDGE: u32 = 0x5E5A50;
const DECK: u32 = 0x8B6A40;
const STONE: u32 = 0x9A9A9A;
const STONE_DARK: u32 = 0x6E6E6E;
const PAD: [u32; 2] = [0x3050C8, 0x30A040];

fn hash(x: i32, y: i32, seed: u32) -> u32 {
    let mut h = (x as u32).wrapping_mul(0x9E37_79B1)
        ^ (y as u32).wrapping_mul(0x85EB_CA77)
        ^ seed.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^ (h >> 15)
}

fn value_noise(x: f32, y: f32, seed: u32) -> f32 {
    let (x0, y0) = (x.floor(), y.floor());
    let smooth = |t: f32| t * t * (3.0 - 2.0 * t);
    let (sx, sy) = (smooth(x - x0), smooth(y - y0));
    let (ix, iy) = (x0 as i32, y0 as i32);
    let at = |dx: i32, dy: i32| (hash(ix + dx, iy + dy, seed) & 0xFFFF) as f32 / 65535.0;
    let top = at(0, 0) + (at(1, 0) - at(0, 0)) * sx;
    let bottom = at(0, 1) + (at(1, 1) - at(0, 1)) * sx;
    top + (bottom - top) * sy
}

/// Fractal noise around 0.5, largest features `scale` metres across.
fn fbm(x: f32, y: f32, scale: f32, seed: u32) -> f32 {
    let (mut sum, mut amp, mut norm, mut freq) = (0.0, 1.0, 0.0, 1.0 / scale);
    for octave in 0..6 {
        sum += value_noise(x * freq, y * freq, seed + octave) * amp;
        norm += amp;
        amp *= 0.5;
        freq *= 2.0;
    }
    sum / norm
}

fn smoothstep(edge0: f32, edge1: f32, x: f32) -> f32 {
    let t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// A little brightness noise on a quarter of the cells, so distances read like AoS maps
/// without giving every cell its own colour entry.
fn jitter(rgb: u32, x: i32, y: i32, z: i32) -> u32 {
    let d: i32 = match hash(x, y, z as u32 ^ 0x5151) & 7 {
        0 => 8,
        1 => -8,
        _ => return rgb,
    };
    let ch = |shift: u32| (((rgb >> shift) & 0xFF) as i32 + d).clamp(0, 255) as u32;
    ch(16) << 16 | ch(8) << 8 | ch(0)
}

/// Position across the road through `v`, if it is on one: 0..6 from one edge to the other.
fn road_lane(v: i32) -> Option<i32> {
    let m = (v - ROAD_OFFSET + ROAD_HALF).rem_euclid(ROAD_SPACING);
    (m < 2 * ROAD_HALF).then_some(m)
}

/// Centre of the road line nearest to `v`.
fn road_centre(v: i32) -> i32 {
    (v - ROAD_OFFSET + ROAD_SPACING / 2).div_euclid(ROAD_SPACING) * ROAD_SPACING + ROAD_OFFSET
}

/// One 1 m column: cells `[from, to)` hold `value`, listed bottom-up; the rest is air.
pub type Segments = Vec<(i32, i32, u32)>;

fn push(out: &mut Segments, from: i32, to: i32, value: u32) {
    if from < to {
        out.push((from, to, value));
    }
}

/// Run `f` over row bands of a per-column array on every core.
fn per_row<T: Send>(data: &mut [T], f: impl Fn(i32, &mut [T]) + Sync) {
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get());
    let rows = (SIZE_XY as usize).div_ceil(threads);
    std::thread::scope(|scope| {
        for (band, slice) in data.chunks_mut(rows * SIZE_XY as usize).enumerate() {
            let f = &f;
            scope.spawn(move || {
                for (r, row) in slice.chunks_mut(SIZE_XY as usize).enumerate() {
                    f((band * rows + r) as i32, row);
                }
            });
        }
    });
}

pub struct BigMap {
    /// Terrain surface per column: cells `0..ground` are solid.
    ground: Vec<u8>,
    /// Top colour of the terrain per column (before roads and buildings).
    surface: Vec<u32>,
    /// Coloured cells below the top (exposed sides).
    exposed: Vec<u8>,
    /// Base height of each tower, row by row.
    tower_base: Vec<i32>,
    /// No cell at or above this height.
    max_top: i32,
}

impl std::fmt::Debug for BigMap {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BigMap")
            .field("max_top", &self.max_top)
            .finish_non_exhaustive()
    }
}

impl BigMap {
    pub fn generate() -> Self {
        let n = (SIZE_XY * SIZE_XY) as usize;
        let mut ground = vec![0u8; n];
        per_row(&mut ground, |y, row| {
            for (x, g) in row.iter_mut().enumerate() {
                let x = x as i32;
                let f = fbm(x as f32, y as f32, 512.0, 1);
                // Soft saturation keeps hilltops round instead of flat at the highest height;
                // about 15 % of the map reaches down to the sea.
                let mut h = -5.0 + (0.5 + 0.5 * ((f - 0.5) * 5.0).tanh()) * 30.0;
                // Dry, flat ground around the spawn pads.
                for (sx, sy) in SPAWNS {
                    let d = (((x - sx).pow(2) + (y - sy).pow(2)) as f32).sqrt();
                    h += (SPAWN_GROUND as f32 - h) * (1.0 - smoothstep(24.0, 96.0, d));
                }
                *g = h.floor().clamp(SEA as f32, 40.0) as u8;
            }
        });
        let at = |x: i32, y: i32| {
            ground[(x.clamp(0, SIZE_XY - 1) + y.clamp(0, SIZE_XY - 1) * SIZE_XY) as usize] as i32
        };
        let mut surface = vec![(0u32, 0u8); n];
        per_row(&mut surface, |y, row| {
            for (x, out) in row.iter_mut().enumerate() {
                let x = x as i32;
                let g = at(x, y);
                let low = [(1, 0), (-1, 0), (0, 1), (0, -1)]
                    .iter()
                    .map(|(dx, dy)| at(x + dx, y + dy))
                    .min()
                    .unwrap_or(g);
                let slope = g - low;
                // Grass hue changes over ~100 m, in three steps so chunks share colours.
                let hue = ((fbm(x as f32, y as f32, 128.0, 77) - 0.5) * 8.0 + 1.5).clamp(0.0, 2.9);
                let top = if g <= SEA + 1 {
                    SAND
                } else if g >= 23 {
                    SNOW
                } else if slope >= 3 {
                    ROCK
                } else {
                    GRASS[hue as usize]
                };
                *out = (top, slope.clamp(0, 8) as u8);
            }
        });
        let per_row_towers = SIZE_XY / ROAD_SPACING;
        let mut tower_base = Vec::new();
        for ty in 0..per_row_towers {
            for tx in 0..per_row_towers {
                let (cx, cy) = (
                    tx * ROAD_SPACING + ROAD_OFFSET,
                    ty * ROAD_SPACING + ROAD_OFFSET,
                );
                let mut base = ROAD_MIN;
                for y in cy - TOWER_HALF..cy + TOWER_HALF {
                    for x in cx - TOWER_HALF..cx + TOWER_HALF {
                        base = base.max(at(x, y));
                    }
                }
                tower_base.push(base);
            }
        }
        let highest = ground.iter().copied().max().unwrap_or(0) as i32;
        let max_top = highest.max(*tower_base.iter().max().unwrap_or(&0)) + TOWER_HEIGHT + 1;
        Self {
            ground,
            surface: surface.iter().map(|s| s.0).collect(),
            exposed: surface.iter().map(|s| s.1).collect(),
            tower_base,
            max_top,
        }
    }

    fn index(x: i32, y: i32) -> usize {
        (x + y * SIZE_XY) as usize
    }

    /// The tower whose footprint holds column (x, y): its centre and base height.
    fn tower_at(&self, x: i32, y: i32) -> Option<(i32, i32, i32)> {
        let (cx, cy) = (road_centre(x), road_centre(y));
        let inside = |v: i32, c: i32| (c - TOWER_HALF..c + TOWER_HALF).contains(&v);
        if !inside(x, cx) || !inside(y, cy) {
            return None;
        }
        let per_row = SIZE_XY / ROAD_SPACING;
        let (tx, ty) = (
            (cx - ROAD_OFFSET) / ROAD_SPACING,
            (cy - ROAD_OFFSET) / ROAD_SPACING,
        );
        Some((cx, cy, self.tower_base[(tx + ty * per_row) as usize]))
    }

    /// The segments of column (x, y), bottom-up.
    pub fn column(&self, x: i32, y: i32, out: &mut Segments) {
        out.clear();
        let i = Self::index(x, y);
        let g = self.ground[i] as i32;
        let exposed = (self.exposed[i] as i32).min(g - 1);
        let mut top = self.surface[i];
        let side = if top == ROCK || top == SNOW {
            ROCK_SIDE
        } else {
            SOIL
        };
        let tower = self.tower_at(x, y);
        if tower.is_some() {
            top = STONE_DARK;
        }
        for (s, (sx, sy)) in SPAWNS.iter().enumerate() {
            if (x - sx).abs() < 8 && (y - sy).abs() < 8 {
                top = PAD[s];
            }
        }
        let lane = road_lane(x).or(road_lane(y));
        let edge = lane.is_some_and(|l| l == 0 || l == 2 * ROAD_HALF - 1);
        let road = if edge { ROAD_EDGE } else { ROAD };
        if lane.is_some() && g >= ROAD_MIN && top != PAD[0] && top != PAD[1] {
            top = road;
        }
        push(out, 0, g - exposed - 1, DIRT);
        push(out, g - exposed - 1, g - 1, solid(side));
        push(out, g - 1, g, solid(jitter(top, x, y, g - 1)));

        if let Some((cx, cy, base)) = tower {
            Self::tower(x - cx, y - cy, x, y, g, base, out);
        } else if lane.is_some() && g < ROAD_MIN {
            if g > SEA {
                // Embankment up to the road height.
                push(out, g, ROAD_MIN - 1, solid(SOIL));
                push(
                    out,
                    ROAD_MIN - 1,
                    ROAD_MIN,
                    solid(jitter(road, x, y, ROAD_MIN - 1)),
                );
            } else {
                // Bridge over the sea: stone pillars every 16 m under the edges, a plank deck
                // and rails.
                let along = if road_lane(x).is_some() { y } else { x };
                if edge && along.rem_euclid(16) < 2 {
                    push(out, g, ROAD_MIN - 1, solid(STONE));
                }
                push(out, ROAD_MIN - 1, ROAD_MIN, solid(DECK));
                if edge {
                    push(out, ROAD_MIN, ROAD_MIN + 1, solid(DECK));
                }
            }
        }
    }

    /// One column of a hollow tower (local position lx, ly from its centre): doors on every
    /// side, windows, floors at 8 m and 16 m and a roof, each with a 2 m hole in a different
    /// corner, and battlements.
    fn tower(lx: i32, ly: i32, x: i32, y: i32, g: i32, base: i32, out: &mut Segments) {
        push(out, g, base, solid(STONE_DARK));
        let top = base + TOWER_HEIGHT;
        let wall =
            lx == -TOWER_HALF || lx == TOWER_HALF - 1 || ly == -TOWER_HALF || ly == TOWER_HALF - 1;
        if wall {
            let middle = (-1..1).contains(&lx) || (-1..1).contains(&ly);
            let openings: &[(i32, i32)] = if middle {
                &[(0, 3), (10, 12), (18, 20)]
            } else {
                &[]
            };
            let mut z = base;
            for (from, to) in openings {
                push(out, z, base + from, solid(jitter(STONE, x, y, z)));
                z = base + to;
            }
            push(out, z, top, solid(jitter(STONE, x, y, z)));
            if (x + y).rem_euclid(2) == 0 {
                push(out, top, top + 1, solid(STONE));
            }
        } else {
            for (k, level) in [base + 7, base + 15, top - 1].into_iter().enumerate() {
                let hole = match k {
                    0 => lx >= 1 && ly >= 1,
                    1 => lx <= -2 && ly <= -2,
                    _ => lx >= 1 && ly <= -2,
                };
                if !hole {
                    push(out, level, level + 1, solid(STONE_DARK));
                }
            }
        }
    }

    /// The cells of package chunk (cx, cy, cz).
    pub fn chunk(&self, cx: u32, cy: u32, cz: u32) -> ChunkCells {
        let z0 = cz as i32 * 16;
        let mut cells = ChunkCells::filled(AIR);
        if z0 >= self.max_top {
            return cells;
        }
        let mut segments = Segments::new();
        for ly in 0..16 {
            for lx in 0..16 {
                self.column(cx as i32 * 16 + lx, cy as i32 * 16 + ly, &mut segments);
                for &(from, to, value) in &segments {
                    for z in from.max(z0)..to.min(z0 + 16) {
                        cells.cells[(lx + 16 * (ly + 16 * (z - z0))) as usize] = value;
                    }
                }
            }
        }
        cells
    }

    /// Highest cell of every column, for the overview.
    pub fn top_map(&self) -> TopMap {
        let mut top = vec![None; (SIZE_XY * SIZE_XY) as usize];
        per_row(&mut top, |y, row| {
            let mut segments = Segments::new();
            for (x, out) in row.iter_mut().enumerate() {
                self.column(x as i32, y, &mut segments);
                let &(_, to, value) = segments.iter().max_by_key(|s| s.1).expect("ground");
                let rgb = match value {
                    // Nothing above the floor: the sea.
                    _ if to <= SEA => WATER_COLOUR,
                    WATER => WATER_COLOUR,
                    DIRT => 0x6B4F2E,
                    v => v & 0xFF_FFFF,
                };
                *out = Some((rgb, (to - 1) as u8));
            }
        });
        top
    }

    pub fn metadata() -> MapMetadata {
        let pad = |(x, y): (i32, i32)| Area {
            min: [(x - 6) as f32, (y - 6) as f32, SPAWN_GROUND as f32],
            max: [(x + 6) as f32, (y + 6) as f32, SPAWN_GROUND as f32],
        };
        MapMetadata {
            name: "Big Map".into(),
            author: "WebSpades".into(),
            description: "Generated 2 km test map for region streaming and the minimap (CC0)."
                .into(),
            spawns: vec![
                TeamSpawn {
                    team: 0,
                    areas: vec![pad(SPAWNS[0])],
                },
                TeamSpawn {
                    team: 1,
                    areas: vec![pad(SPAWNS[1])],
                },
            ],
            ..MapMetadata::default()
        }
    }

    /// The Roblox package for this map.
    pub fn package(&self) -> std::io::Result<roblox::Package> {
        let metadata = Self::metadata();
        let info = PackageInfo {
            size: [SIZE_XY as u32 * 2, SIZE_XY as u32 * 2, SIZE_Z as u32 * 2],
            water_level: None,
            metadata: &metadata,
        };
        roblox::build(&info, |cx, cy, cz| self.chunk(cx, cy, cz), &self.top_map())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roads_and_towers_are_on_the_grid() {
        assert_eq!(road_lane(125), Some(0));
        assert_eq!(road_lane(130), Some(5));
        assert_eq!(road_lane(131), None);
        assert_eq!(road_lane(124), None);
        assert_eq!(road_centre(130), 128);
        assert_eq!(road_centre(300), 384);
        assert_eq!(road_centre(0), 128);
    }

    #[test]
    fn columns_are_sorted_and_inside_the_world() {
        let map = BigMap::generate();
        let mut segments = Segments::new();
        for y in (0..SIZE_XY).step_by(7) {
            for x in (0..SIZE_XY).step_by(5) {
                map.column(x, y, &mut segments);
                let mut z = 0;
                for &(from, to, _) in &segments {
                    assert!(
                        from >= z && to > from && to <= map.max_top,
                        "{x},{y}: {segments:?}"
                    );
                    z = to;
                }
                assert_eq!(segments[0].0, 0, "solid from the floor");
            }
        }
        // The spawn pads are dry, flat and coloured.
        for (s, (sx, sy)) in SPAWNS.iter().enumerate() {
            map.column(*sx, *sy, &mut segments);
            let &(_, to, value) = segments.last().unwrap();
            assert_eq!(to, SPAWN_GROUND);
            assert_eq!(value & 0xFF_0000, solid(PAD[s]) & 0xFF_0000);
        }
        // A tower at the first crossing, with a door.
        let (cx, cy, base) = map.tower_at(128, 128).unwrap();
        assert_eq!((cx, cy), (128, 128));
        map.column(128, 124, &mut segments);
        assert!(segments.iter().any(|s| s.1 == base + TOWER_HEIGHT));
        assert!(
            segments.iter().all(|s| s.1 <= base || s.0 >= base + 3),
            "door: {segments:?}"
        );
    }
}
