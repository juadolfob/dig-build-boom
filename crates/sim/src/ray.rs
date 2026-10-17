//! Ray casting through the voxel world and against player boxes, plus hit zones.

use crate::coords::{BLOCK_SIZE, BlockPos};
use crate::world::World;

/// A block hit by a ray.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BlockHit {
    pub pos: BlockPos,
    /// Outward normal of the face that was hit (one axis is ±1).
    pub normal: [i32; 3],
    /// Distance from the ray origin (m).
    pub distance: f32,
}

impl BlockHit {
    /// The empty position in front of the hit face.
    pub fn in_front(&self) -> BlockPos {
        BlockPos::new(
            self.pos.x + self.normal[0],
            self.pos.y + self.normal[1],
            self.pos.z + self.normal[2],
        )
    }
}

/// Walk the blocks along a ray (Amanatides & Woo) and return the first solid one within
/// `max_distance` meters. `dir` must be normalised.
pub fn cast_blocks(
    world: &World,
    origin: [f32; 3],
    dir: [f32; 3],
    max_distance: f32,
) -> Option<BlockHit> {
    let mut cell = BlockPos::containing(origin);
    if world.is_solid(cell) {
        return Some(BlockHit {
            pos: cell,
            normal: [0, 0, 0],
            distance: 0.0,
        });
    }
    let mut c = [cell.x, cell.y, cell.z];
    let mut step = [0i32; 3];
    let mut t_max = [f32::INFINITY; 3];
    let mut t_delta = [f32::INFINITY; 3];
    for a in 0..3 {
        if dir[a] > 0.0 {
            step[a] = 1;
            t_max[a] = ((c[a] + 1) as f32 * BLOCK_SIZE - origin[a]) / dir[a];
            t_delta[a] = BLOCK_SIZE / dir[a];
        } else if dir[a] < 0.0 {
            step[a] = -1;
            t_max[a] = (c[a] as f32 * BLOCK_SIZE - origin[a]) / dir[a];
            t_delta[a] = -BLOCK_SIZE / dir[a];
        }
    }
    loop {
        let axis = if t_max[0] < t_max[1] {
            if t_max[0] < t_max[2] { 0 } else { 2 }
        } else if t_max[1] < t_max[2] {
            1
        } else {
            2
        };
        let distance = t_max[axis];
        if distance > max_distance {
            return None;
        }
        c[axis] += step[axis];
        t_max[axis] += t_delta[axis];
        cell = BlockPos::new(c[0], c[1], c[2]);
        if world.is_solid(cell) {
            let mut normal = [0; 3];
            normal[axis] = -step[axis];
            return Some(BlockHit {
                pos: cell,
                normal,
                distance,
            });
        }
    }
}

/// Distance along a ray to an axis-aligned box, if it hits (slab test). `dir` must be normalised.
pub fn ray_box(origin: [f32; 3], dir: [f32; 3], min: [f32; 3], max: [f32; 3]) -> Option<f32> {
    let mut near = 0.0f32;
    let mut far = f32::INFINITY;
    for a in 0..3 {
        if dir[a] == 0.0 {
            if origin[a] < min[a] || origin[a] > max[a] {
                return None;
            }
            continue;
        }
        let (mut t0, mut t1) = ((min[a] - origin[a]) / dir[a], (max[a] - origin[a]) / dir[a]);
        if t0 > t1 {
            std::mem::swap(&mut t0, &mut t1);
        }
        near = near.max(t0);
        far = far.min(t1);
        if near > far {
            return None;
        }
    }
    Some(near)
}

/// What a ray hit first.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Hit<T> {
    Block(BlockHit),
    Target {
        id: T,
        point: [f32; 3],
        distance: f32,
    },
}

/// The first solid block or target box along a ray within `max_distance`.
pub fn first_hit<T: Copy>(
    world: &World,
    origin: [f32; 3],
    dir: [f32; 3],
    max_distance: f32,
    targets: impl IntoIterator<Item = (T, [f32; 3], [f32; 3])>,
) -> Option<Hit<T>> {
    let block = cast_blocks(world, origin, dir, max_distance);
    let limit = block.map_or(max_distance, |b| b.distance);
    let target = targets
        .into_iter()
        .filter_map(|(id, min, max)| ray_box(origin, dir, min, max).map(|d| (id, d)))
        .filter(|(_, d)| *d <= limit)
        .min_by(|a, b| a.1.total_cmp(&b.1));
    match target {
        Some((id, distance)) => Some(Hit::Target {
            id,
            point: [
                origin[0] + dir[0] * distance,
                origin[1] + dir[1] * distance,
                origin[2] + dir[2] * distance,
            ],
            distance,
        }),
        None => block.map(Hit::Block),
    }
}

/// Part of a player's body that was hit.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Zone {
    Head,
    Torso,
    Arms,
    Legs,
}

impl Zone {
    /// Index into damage tables ordered head, torso, arms, legs.
    pub const fn index(self) -> usize {
        match self {
            Zone::Head => 0,
            Zone::Torso => 1,
            Zone::Arms => 2,
            Zone::Legs => 3,
        }
    }
}

/// Legs below this fraction of the box height.
pub const LEGS_TOP: f32 = 0.37;
/// Head from this fraction of the box height upward.
pub const HEAD_BOTTOM: f32 = 0.72;
/// Half width of the head area (m).
pub const HEAD_HALF_WIDTH: f32 = 0.3;
/// Hits further than this to the side at torso height are arms (m).
pub const ARM_OFFSET: f32 = 0.3;

/// The zone hit by a ray (`origin`, `dir`) that struck a player's box at `point`. The player's
/// box stands at `base` (bottom centre), is `height` tall, and faces `yaw`.
///
/// Above 72% of the height the ray counts as a head hit only if its path crosses the 0.6 m wide
/// head box; otherwise it is a torso hit. Between 37% and 72%, hits more than 0.3 m to the side
/// (along the player's right vector) are arms.
pub fn hit_zone(
    base: [f32; 3],
    height: f32,
    yaw: f32,
    origin: [f32; 3],
    dir: [f32; 3],
    point: [f32; 3],
) -> Zone {
    let head_min = [
        base[0] - HEAD_HALF_WIDTH,
        base[1] - HEAD_HALF_WIDTH,
        base[2] + height * HEAD_BOTTOM,
    ];
    let head_max = [
        base[0] + HEAD_HALF_WIDTH,
        base[1] + HEAD_HALF_WIDTH,
        base[2] + height,
    ];
    if ray_box(origin, dir, head_min, head_max).is_some() {
        return Zone::Head;
    }
    let frac = (point[2] - base[2]) / height;
    let (sy, cy) = (libm::sinf(yaw), libm::cosf(yaw));
    let lateral = (point[0] - base[0]) * sy - (point[1] - base[1]) * cy;
    if frac < LEGS_TOP {
        Zone::Legs
    } else if frac >= HEAD_BOTTOM || lateral.abs() <= ARM_OFFSET {
        Zone::Torso
    } else {
        Zone::Arms
    }
}

/// Unit view direction from yaw (around +Z from +X) and pitch (up from horizontal).
pub fn view_direction(yaw: f32, pitch: f32) -> [f32; 3] {
    let (sy, cy) = (libm::sinf(yaw), libm::cosf(yaw));
    let (sp, cp) = (libm::sinf(pitch), libm::cosf(pitch));
    [cy * cp, sy * cp, sp]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::block::Cell;
    use crate::world::WorldSize;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    fn world_with_wall() -> World {
        let mut w = World::new(WorldSize::new(64, 64, 64)).unwrap();
        for y in 0..64 {
            for z in 2..20 {
                w.set_cell_raw(BlockPos::new(40, y, z), Cell::DIRT); // wall face at x = 20 m
            }
        }
        w
    }

    #[test]
    fn ray_hits_wall_face() {
        let w = world_with_wall();
        let hit = cast_blocks(&w, [10.0, 10.0, 5.0], [1.0, 0.0, 0.0], 50.0).unwrap();
        assert_eq!(hit.pos, BlockPos::new(40, 20, 10));
        assert_eq!(hit.normal, [-1, 0, 0]);
        assert!((hit.distance - 10.0).abs() < 1e-4);
        assert_eq!(hit.in_front(), BlockPos::new(39, 20, 10));
    }

    #[test]
    fn ray_out_of_range() {
        let w = world_with_wall();
        assert!(cast_blocks(&w, [10.0, 10.0, 5.0], [1.0, 0.0, 0.0], 9.0).is_none());
    }

    #[test]
    fn diagonal_ray_finds_floor() {
        let w = World::new(WorldSize::new(64, 64, 64)).unwrap();
        let d = 1.0 / 2f32.sqrt();
        let hit = cast_blocks(&w, [5.0, 5.0, 5.0], [d, 0.0, -d], 20.0).unwrap();
        assert_eq!(hit.pos.z, 1, "floor layer");
        assert_eq!(hit.normal, [0, 0, 1]);
    }

    #[test]
    fn wall_stops_target_behind_it() {
        let w = world_with_wall();
        let behind = (1u8, [21.0, 9.5, 4.0], [22.0, 10.5, 7.0]);
        let hit = first_hit(&w, [10.0, 10.0, 5.0], [1.0, 0.0, 0.0], 128.0, [behind]);
        assert!(matches!(hit, Some(Hit::Block(_))));
    }

    #[test]
    fn nearest_target_wins() {
        let w = World::new(WorldSize::new(64, 64, 64)).unwrap();
        let near = (1u8, [12.0, 9.5, 4.0], [13.0, 10.5, 7.0]);
        let far = (2u8, [15.0, 9.5, 4.0], [16.0, 10.5, 7.0]);
        match first_hit(&w, [10.0, 10.0, 5.0], [1.0, 0.0, 0.0], 128.0, [far, near]) {
            Some(Hit::Target { id, .. }) => assert_eq!(id, 1),
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn standing_player_zones() {
        let base = [0.0, 0.0, 0.0];
        let zone = |from: [f32; 3], at: [f32; 3]| {
            let d = [at[0] - from[0], at[1] - from[1], at[2] - from[2]];
            let len = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt();
            let dir = d.map(|v| v / len);
            // The point where the ray enters the 0.9 m box.
            let (min, max) = ([-0.45, -0.45, 0.0], [0.45, 0.45, 2.7]);
            let t = ray_box(from, dir, min, max).expect("ray hits the box");
            let point = [
                from[0] + dir[0] * t,
                from[1] + dir[1] * t,
                from[2] + dir[2] * t,
            ];
            hit_zone(base, 2.7, 0.0, from, dir, point)
        };
        // Facing +X, shot from the front (−X side): the right vector is −Y.
        assert_eq!(zone([-10.0, 0.0, 2.3], [0.0, 0.0, 2.3]), Zone::Head);
        assert_eq!(zone([-10.0, -0.4, 1.5], [0.0, -0.4, 1.5]), Zone::Arms);
        assert_eq!(zone([-10.0, 0.1, 1.5], [0.0, 0.1, 1.5]), Zone::Torso);
        assert_eq!(zone([-10.0, 0.0, 0.5], [0.0, 0.0, 0.5]), Zone::Legs);
        assert_eq!(
            zone([-10.0, 0.42, 2.3], [0.0, 0.42, 2.3]),
            Zone::Torso,
            "beside the head"
        );
    }

    #[test]
    fn view_direction_matches_movement_forward() {
        let d = view_direction(0.0, 0.0);
        assert_eq!(d, [1.0, 0.0, 0.0]);
        let up = view_direction(0.0, core::f32::consts::FRAC_PI_2);
        assert!((up[2] - 1.0).abs() < 1e-6);
    }
}
