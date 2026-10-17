//! Placeholder visuals until real models exist: player boxes in team colours with their held
//! tool, the first-person tool, bullet tracers, the block placement preview, and the palette.

use webspades_sim::building::aligned_cube;
use webspades_sim::movement::MovementParams;
use webspades_sim::ray::cast_blocks;
use webspades_sim::tools::{Tool, Weapon, rules};
use webspades_sim::world::FLOOR_LAYERS;
use webspades_sim::{BLOCK_SIZE, BlockPos, World};

use crate::render::{BoxInstance, LineVertex};
use crate::session::{RemoteView, TRACER_TIME, Tracer};

/// Team colours: Blue, Green.
pub const TEAM_COLOURS: [u32; 2] = [0x2F5FE0, 0x3FB04F];

pub fn rgba(rgb: u32, alpha: f32) -> [f32; 4] {
    [
        ((rgb >> 16) & 0xFF) as f32 / 255.0,
        ((rgb >> 8) & 0xFF) as f32 / 255.0,
        (rgb & 0xFF) as f32 / 255.0,
        alpha,
    ]
}

pub fn team_colour(team: u8) -> u32 {
    TEAM_COLOURS[team as usize & 1]
}

/// The 8 × 8 block colour palette in the AoS layout: the left column is greys, the other
/// columns are hues, rows go from light (top) to dark (bottom).
pub fn palette() -> [[u32; 8]; 8] {
    let mut out = [[0u32; 8]; 8];
    for (row, line) in out.iter_mut().enumerate() {
        let lightness = 0.85 - row as f32 * 0.1;
        for (col, cell) in line.iter_mut().enumerate() {
            *cell = if col == 0 {
                let v = (lightness * 255.0) as u32;
                v << 16 | v << 8 | v
            } else {
                hsl((col - 1) as f32 / 7.0, 0.65, lightness * 0.8)
            };
        }
    }
    out
}

fn hsl(h: f32, s: f32, l: f32) -> u32 {
    let c = (1.0 - (2.0 * l - 1.0).abs()) * s;
    let hp = h * 6.0;
    let x = c * (1.0 - (hp % 2.0 - 1.0).abs());
    let (r, g, b) = match hp as u32 {
        0 => (c, x, 0.0),
        1 => (x, c, 0.0),
        2 => (0.0, c, x),
        3 => (0.0, x, c),
        4 => (x, 0.0, c),
        _ => (c, 0.0, x),
    };
    let m = l - c / 2.0;
    let ch = |v: f32| (((v + m).clamp(0.0, 1.0)) * 255.0) as u32;
    ch(r) << 16 | ch(g) << 8 | ch(b)
}

/// Other players: a team-coloured body box plus a small box for the held tool.
pub fn player_boxes(views: &[RemoteView], p: &MovementParams) -> Vec<BoxInstance> {
    let mut out = Vec::with_capacity(views.len() * 2);
    for v in views {
        let height = if v.crouched {
            p.crouched_height
        } else {
            p.standing_height
        };
        out.push(BoxInstance {
            base: v.pos,
            size: [p.half_width * 2.0, p.half_width * 2.0, height],
            colour: rgba(team_colour(v.team), 1.0),
        });
        let (sy, cy) = v.yaw.sin_cos();
        let hand = height * 0.55;
        let (size, colour) = held_box(v.tool, v.colour);
        out.push(BoxInstance {
            base: [
                v.pos[0] + cy * 0.6 + sy * 0.25,
                v.pos[1] + sy * 0.6 - cy * 0.25,
                v.pos[2] + hand,
            ],
            size,
            colour,
        });
    }
    out
}

fn held_box(tool: Tool, colour: u32) -> ([f32; 3], [f32; 4]) {
    match tool {
        Tool::Spade => ([0.2, 0.2, 0.4], rgba(0x8A6A3A, 1.0)),
        Tool::Block => ([0.25, 0.25, 0.25], rgba(colour, 1.0)),
        Tool::Gun => ([0.35, 0.35, 0.15], rgba(0x2A2A2A, 1.0)),
    }
}

/// The held tool in camera space (x forward, y left, z up): simple shapes per tool and gun.
/// `kick` (0–1) pulls the tool back briefly after use.
pub fn held_tool(tool: Tool, weapon: Weapon, colour: u32, kick: f32) -> Vec<BoxInstance> {
    let dark = rgba(0x2B2B2B, 1.0);
    let wood = rgba(0x7A5530, 1.0);
    let steel = rgba(0x6E737A, 1.0);
    let back = -0.08 * kick;
    let at = |x: f32, y: f32, z: f32, size: [f32; 3], colour: [f32; 4]| BoxInstance {
        base: [x + back, y, z],
        size,
        colour,
    };
    match tool {
        Tool::Gun => match weapon {
            Weapon::Rifle => vec![
                at(0.55, -0.22, -0.30, [0.70, 0.045, 0.05], dark),
                at(0.30, -0.22, -0.35, [0.30, 0.07, 0.08], wood),
                at(0.18, -0.22, -0.40, [0.08, 0.06, 0.10], wood),
            ],
            Weapon::Smg => vec![
                at(0.48, -0.22, -0.30, [0.45, 0.06, 0.07], dark),
                at(0.42, -0.22, -0.42, [0.06, 0.05, 0.14], steel),
                at(0.28, -0.22, -0.38, [0.08, 0.05, 0.10], dark),
            ],
            Weapon::Shotgun => vec![
                at(0.52, -0.22, -0.30, [0.62, 0.07, 0.07], steel),
                at(0.48, -0.22, -0.36, [0.30, 0.06, 0.05], wood),
                at(0.24, -0.22, -0.38, [0.16, 0.08, 0.10], wood),
            ],
        },
        Tool::Spade => vec![
            at(0.45, -0.25, -0.45, [0.05, 0.05, 0.45], wood),
            at(0.45, -0.25, -0.12, [0.03, 0.20, 0.22], steel),
        ],
        Tool::Block => vec![at(
            0.45,
            -0.25,
            -0.40,
            [0.18, 0.18, 0.18],
            rgba(colour, 1.0),
        )],
    }
}

/// Tracers as fading line segments.
pub fn tracer_lines(tracers: &[Tracer]) -> Vec<LineVertex> {
    let mut out = Vec::with_capacity(tracers.len() * 2);
    for t in tracers {
        let alpha = 1.0 - t.age / TRACER_TIME;
        // Start a little ahead so the line doesn't cover the shooter's view.
        let d = [
            t.to[0] - t.from[0],
            t.to[1] - t.from[1],
            t.to[2] - t.from[2],
        ];
        let len = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt().max(1e-4);
        let start = 0.8f32.min(len);
        let from = [
            t.from[0] + d[0] / len * start,
            t.from[1] + d[1] / len * start,
            t.from[2] + d[2] / len * start,
        ];
        out.push(LineVertex {
            pos: from,
            colour: [1.0, 0.95, 0.6, alpha * 0.9],
        });
        out.push(LineVertex {
            pos: t.to,
            colour: [1.0, 0.85, 0.4, alpha * 0.4],
        });
    }
    out
}

/// The cells a placement would fill right now, mirroring the server's rule (preview only).
pub fn placement_cells(world: &World, eye: [f32; 3], view: [f32; 3], fine: bool) -> Vec<BlockPos> {
    let Some(hit) = cast_blocks(world, eye, view, rules::BUILD_REACH) else {
        return Vec::new();
    };
    let target = hit.in_front();
    let candidates: Vec<BlockPos> = if fine {
        vec![target]
    } else {
        aligned_cube(target).to_vec()
    };
    if candidates.iter().any(|c| !world.size().contains(*c)) {
        return Vec::new();
    }
    candidates
        .into_iter()
        .filter(|c| c.z >= FLOOR_LAYERS && !world.is_solid(*c))
        .collect()
}

/// Outline of the bounding box of `cells` as 12 line segments.
pub fn outline(cells: &[BlockPos], colour: [f32; 4]) -> Vec<LineVertex> {
    let Some(first) = cells.first() else {
        return Vec::new();
    };
    let (mut lo, mut hi) = (*first, *first);
    for c in cells {
        lo = BlockPos::new(lo.x.min(c.x), lo.y.min(c.y), lo.z.min(c.z));
        hi = BlockPos::new(hi.x.max(c.x), hi.y.max(c.y), hi.z.max(c.z));
    }
    let e = 0.01;
    let a = lo.min_corner().map(|v| v - e);
    let b = hi.min_corner().map(|v| v + BLOCK_SIZE + e);
    let corner = |i: usize| {
        [
            if i & 1 == 0 { a[0] } else { b[0] },
            if i & 2 == 0 { a[1] } else { b[1] },
            if i & 4 == 0 { a[2] } else { b[2] },
        ]
    };
    let mut out = Vec::with_capacity(24);
    for i in 0..8usize {
        for bit in [1usize, 2, 4] {
            if i & bit == 0 {
                out.push(LineVertex {
                    pos: corner(i),
                    colour,
                });
                out.push(LineVertex {
                    pos: corner(i | bit),
                    colour,
                });
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use webspades_sim::block::Cell;
    use webspades_sim::{World, WorldSize};

    #[test]
    fn palette_has_greys_and_distinct_colours() {
        let p = palette();
        assert_eq!(p[0][0] >> 16, p[0][0] & 0xFF, "left column is grey");
        let all: std::collections::BTreeSet<u32> = p.iter().flatten().copied().collect();
        assert!(all.len() >= 60);
    }

    #[test]
    fn preview_matches_the_1m_rule() {
        let mut w = World::new(WorldSize::new(64, 64, 64)).unwrap();
        for x in 0..64 {
            for y in 0..64 {
                for z in 2..8 {
                    w.set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
                }
            }
        }
        let eye: [f32; 3] = [10.0, 10.0, 6.25];
        let target = [13.2, 10.2, 4.0];
        let d = [target[0] - eye[0], target[1] - eye[1], target[2] - eye[2]];
        let len = (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt();
        let view = d.map(|v| v / len);
        assert_eq!(placement_cells(&w, eye, view, false).len(), 8);
        assert_eq!(placement_cells(&w, eye, view, true).len(), 1);
        assert_eq!(
            outline(&placement_cells(&w, eye, view, false), [1.0; 4]).len(),
            24
        );
    }
}
