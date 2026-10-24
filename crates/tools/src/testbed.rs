//! A small generated test map (128 m × 128 m × 32 m), free to ship (CC0), with a feature for
//! each movement and building rule that needs a playtest:
//! - a lake 4.5 m deep with a low bank (0.5 m above the water) and a stone quay (2.0 m above);
//! - a row of walls from 0.5 m to 5 m high for stepping, climbing and ledge grabs;
//! - stairs up to a 15 m tower for fall damage;
//! - a small house (overhang shading, cover);
//! - a checkerboard of 0.5 m blocks (half-meter detail);
//! - Blue and Green spawn pads.
//!
//! All coordinates below are in 0.5 m blocks.

use webspades_sim::block::{Cell, Rgb};
use webspades_sim::map::{Area, MapMetadata, TeamSpawn};
use webspades_sim::{BlockPos, World, WorldSize};

/// Top of the ground (exclusive), 8.0 m.
pub const GROUND: i32 = 16;
/// Highest water block; the water surface is at 7.5 m.
pub const WATER_LEVEL: i32 = 14;

fn fill(world: &mut World, from: (i32, i32, i32), to: (i32, i32, i32), cell: Cell) {
    for z in from.2..to.2 {
        for y in from.1..to.1 {
            for x in from.0..to.0 {
                world.set_cell_raw(BlockPos::new(x, y, z), cell);
            }
        }
    }
}

fn solid(hex: u32) -> Cell {
    Cell::Solid(Some(Rgb::from_hex(hex)))
}

/// A little per-1 m variation so the grid and distances are easy to read, like AoS maps.
fn shade(hex: u32, x: i32, y: i32) -> Cell {
    let v = (x / 2 * 7 + y / 2 * 13) % 5 - 2;
    let c = Rgb::from_hex(hex);
    let f = |ch: u8| (ch as i32 + v * 4).clamp(0, 255) as u8;
    Cell::Solid(Some(Rgb::new(f(c.r), f(c.g), f(c.b))))
}

pub fn generate() -> (World, MapMetadata) {
    let mut w = World::new(WorldSize::new(256, 256, 64)).expect("valid size");
    w.set_water_level(Some(WATER_LEVEL))
        .expect("inside the world");

    // Ground: dirt with a 1 m grass top (kept 1 m thick so cells stay whole).
    fill(&mut w, (0, 0, 2), (256, 256, GROUND - 2), Cell::DIRT);
    for y in 0..256 {
        for x in 0..256 {
            for z in GROUND - 2..GROUND {
                w.set_cell_raw(BlockPos::new(x, y, z), shade(0x4E8A3A, x, y));
            }
        }
    }

    // Lake (70–110 m × 10–50 m): sand bed at 3.0 m, water up to 7.5 m.
    fill(&mut w, (140, 20, 6), (220, 100, GROUND), Cell::Air);
    for y in 20..100 {
        for x in 140..220 {
            for z in 4..6 {
                w.set_cell_raw(BlockPos::new(x, y, z), shade(0xC2B280, x, y));
            }
        }
    }
    fill(
        &mut w,
        (140, 20, 6),
        (220, 100, WATER_LEVEL + 1),
        Cell::Water,
    );
    // Stone quay on the east side, top at 9.5 m (2.0 m above the water).
    for z in 2..19 {
        for y in 16..104 {
            for x in 220..236 {
                w.set_cell_raw(BlockPos::new(x, y, z), shade(0x8A8A8A, x, y));
            }
        }
    }

    // Wall row at 75–76 m: 0.5, 1, 1.5, 2, 2.5, 3, 4 and 5 m high, 2 m wide, 1 m thick.
    let walls = [
        (1, 0xE6194B),
        (2, 0xF58231),
        (3, 0xFFE119),
        (4, 0xBFEF45),
        (5, 0x3CB44B),
        (6, 0x42D4F4),
        (8, 0x4363D8),
        (10, 0x911EB4),
    ];
    for (i, (height, colour)) in walls.iter().enumerate() {
        let x0 = 20 + i as i32 * 12;
        fill(
            &mut w,
            (x0, 150, GROUND),
            (x0 + 4, 152, GROUND + height),
            solid(*colour),
        );
    }

    // Stairs of 0.5 m steps (1 m deep) up to a tower platform at 15 m above the ground.
    for i in 0..30 {
        let x0 = 60 + i * 2;
        fill(
            &mut w,
            (x0, 180, GROUND),
            (x0 + 2, 184, GROUND + i + 1),
            shade(0xA0522D, x0, 180),
        );
    }
    fill(
        &mut w,
        (120, 174, GROUND),
        (132, 190, GROUND + 30),
        shade(0x707070, 120, 174),
    );
    fill(
        &mut w,
        (120, 174, GROUND + 28),
        (132, 190, GROUND + 30),
        shade(0xB0B0B0, 120, 174),
    );

    // House (85–95 m × 75–85 m): 3 m walls with a door, flat roof with an overhang.
    fill(
        &mut w,
        (170, 150, GROUND),
        (190, 170, GROUND + 6),
        solid(0xD2B48C),
    );
    fill(
        &mut w,
        (172, 152, GROUND),
        (188, 168, GROUND + 6),
        Cell::Air,
    );
    fill(
        &mut w,
        (178, 150, GROUND),
        (182, 152, GROUND + 5),
        Cell::Air,
    );
    fill(
        &mut w,
        (166, 146, GROUND + 6),
        (194, 174, GROUND + 7),
        solid(0x8B4513),
    );

    // Checkerboard of 0.5 m blocks (50–58 m × 60–68 m), one layer above the grass.
    for y in 120..136 {
        for x in 100..116 {
            let c = if (x + y) % 2 == 0 { 0xFFFFFF } else { 0x202020 };
            w.set_cell_raw(BlockPos::new(x, y, GROUND), solid(c));
        }
    }

    // Spawn pads: Blue (team 0) in the west, Green (team 1) in the east.
    fill(
        &mut w,
        (8, 220, GROUND - 2),
        (32, 244, GROUND),
        shade(0x3050C8, 8, 220),
    );
    fill(
        &mut w,
        (224, 220, GROUND - 2),
        (248, 244, GROUND),
        shade(0x30A040, 224, 220),
    );

    w.compact();
    let metadata = MapMetadata {
        name: "Testbed".into(),
        author: "WebSpades".into(),
        description: "Generated test map for movement, swimming, climbing and building (CC0)."
            .into(),
        spawns: vec![
            TeamSpawn {
                team: 0,
                areas: vec![Area {
                    min: [4.0, 110.0, 8.0],
                    max: [16.0, 122.0, 8.0],
                }],
            },
            TeamSpawn {
                team: 1,
                areas: vec![Area {
                    min: [112.0, 110.0, 8.0],
                    max: [124.0, 122.0, 8.0],
                }],
            },
        ],
        ..MapMetadata::default()
    };
    (w, metadata)
}

/// Blocks checked by the cross-language test (see `tests/map_package.spec.luau`).
pub fn probes() -> Vec<BlockPos> {
    vec![
        BlockPos::new(0, 0, 0),               // floor
        BlockPos::new(10, 10, GROUND - 1),    // grass
        BlockPos::new(10, 10, GROUND),        // air above the grass
        BlockPos::new(150, 50, 10),           // water
        BlockPos::new(150, 50, 5),            // lake bed
        BlockPos::new(225, 50, 18),           // quay top
        BlockPos::new(105, 150, GROUND + 9),  // top of the 5 m wall
        BlockPos::new(100, 120, GROUND),      // checkerboard white
        BlockPos::new(101, 120, GROUND),      // checkerboard black
        BlockPos::new(126, 180, GROUND + 29), // tower top
        BlockPos::new(126, 180, 5),           // dirt under the tower
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn features_are_where_documented() {
        let (w, _) = generate();
        assert!(w.is_solid(BlockPos::new(10, 10, GROUND - 1)));
        assert!(!w.is_solid(BlockPos::new(10, 10, GROUND)));
        assert!(w.block(BlockPos::new(150, 50, WATER_LEVEL)).is_water());
        assert!(!w.block(BlockPos::new(150, 50, WATER_LEVEL + 1)).is_water());
        // Quay top is 2.0 m above the water surface.
        assert!(w.is_solid(BlockPos::new(225, 50, 18)));
        assert!(!w.is_solid(BlockPos::new(225, 50, 19)));
        assert_eq!((19 - (WATER_LEVEL + 1)) as f32 * 0.5, 2.0);
    }
}
