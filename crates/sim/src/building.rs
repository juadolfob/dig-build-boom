//! Which cells building and digging affect.

use crate::coords::{BLOCK_SIZE, BlockPos};

/// The 8 cells of the 1 m cube (2 × 2 × 2 blocks), aligned to the 1 m grid, that contains `pos`.
pub fn aligned_cube(pos: BlockPos) -> [BlockPos; 8] {
    let base = BlockPos::new(
        pos.x.div_euclid(2) * 2,
        pos.y.div_euclid(2) * 2,
        pos.z.div_euclid(2) * 2,
    );
    std::array::from_fn(|i| {
        let i = i as i32;
        BlockPos::new(
            base.x + (i & 1),
            base.y + ((i >> 1) & 1),
            base.z + ((i >> 2) & 1),
        )
    })
}

/// The cells removed by the spade's column dig: the 1 m-aligned 2 × 2 column around `aimed`, from
/// the 1 m layer below it to the 1 m layer above it (2 × 2 × 6 blocks, 1 × 1 × 3 m).
pub fn dig_column(aimed: BlockPos) -> Vec<BlockPos> {
    let (x0, y0) = (aimed.x.div_euclid(2) * 2, aimed.y.div_euclid(2) * 2);
    let layer = aimed.z.div_euclid(2);
    let mut cells = Vec::with_capacity(24);
    for z in (layer - 1) * 2..(layer + 2) * 2 {
        for y in y0..y0 + 2 {
            for x in x0..x0 + 2 {
                cells.push(BlockPos::new(x, y, z));
            }
        }
    }
    cells
}

/// Whether a block overlaps an axis-aligned box given in meters.
pub fn block_overlaps(pos: BlockPos, min: [f32; 3], max: [f32; 3]) -> bool {
    let lo = pos.min_corner();
    (0..3).all(|a| lo[a] < max[a] && lo[a] + BLOCK_SIZE > min[a])
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    #[test]
    fn cube_is_aligned_to_the_1m_grid() {
        let cube = aligned_cube(BlockPos::new(5, 8, 9));
        assert!(cube.contains(&BlockPos::new(4, 8, 8)));
        assert!(cube.contains(&BlockPos::new(5, 9, 9)));
        assert_eq!(
            cube.iter().collect::<std::collections::BTreeSet<_>>().len(),
            8
        );
        for c in cube {
            assert!((4..=5).contains(&c.x) && (8..=9).contains(&c.y) && (8..=9).contains(&c.z));
        }
        // Negative-free but odd/even edge: block 0 and 1 share a cube.
        assert_eq!(
            aligned_cube(BlockPos::new(0, 0, 0)),
            aligned_cube(BlockPos::new(1, 1, 1))
        );
    }

    #[test]
    fn column_is_2x2x6_centred_on_the_aimed_layer() {
        let col = dig_column(BlockPos::new(11, 6, 21));
        assert_eq!(col.len(), 24);
        let zs: std::collections::BTreeSet<i32> = col.iter().map(|c| c.z).collect();
        assert_eq!(
            zs.into_iter().collect::<Vec<_>>(),
            vec![18, 19, 20, 21, 22, 23]
        );
        assert!(
            col.iter()
                .all(|c| (10..=11).contains(&c.x) && (6..=7).contains(&c.y))
        );
    }

    #[test]
    fn overlap_with_player_box() {
        // Player box standing at (2.25, 2.25, 2.0): x/y 1.8..2.7, z 2.0..4.7.
        let (min, max) = ([1.8, 1.8, 2.0], [2.7, 2.7, 4.7]);
        assert!(block_overlaps(BlockPos::new(4, 4, 5), min, max));
        assert!(
            !block_overlaps(BlockPos::new(4, 4, 3), min, max),
            "ground under the feet"
        );
        assert!(!block_overlaps(BlockPos::new(6, 4, 5), min, max));
    }
}
