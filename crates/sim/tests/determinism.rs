//! Cross-target determinism: the same scripted inputs must produce bit-identical movement on
//! native and wasm. CI runs this file on both targets against the same golden hash.

#[cfg(target_arch = "wasm32")]
use wasm_bindgen_test::wasm_bindgen_test as test;
use webspades_sim::block::Cell;
use webspades_sim::movement::{MoveInput, MovementParams, PlayerBody, tick};
use webspades_sim::{BlockPos, World, WorldSize};

/// Hash of every player state over the scripted run. Update only when movement rules change on
/// purpose (and say so in the commit).
const GOLDEN: u64 = 0x1233_c79b_4be3_e37f;

fn rng(state: &mut u32) -> u32 {
    *state ^= *state << 13;
    *state ^= *state >> 17;
    *state ^= *state << 5;
    *state
}

fn course() -> World {
    let mut w = World::new(WorldSize::new(128, 128, 64)).unwrap();
    let mut seed = 0x1234_5678;
    for x in 0..128 {
        for y in 0..128 {
            // Rolling terrain 2–5 blocks high with random pillars, plus a pond.
            let mut top = 3 + ((x / 7 + y / 5) % 4);
            if rng(&mut seed).is_multiple_of(23) {
                top += 2 + (rng(&mut seed) % 4) as i32;
            }
            for z in 2..=top {
                w.set_cell_raw(BlockPos::new(x, y, z), Cell::DIRT);
            }
            if (40..70).contains(&x) && (40..70).contains(&y) {
                for z in 2..=10 {
                    w.set_cell_raw(BlockPos::new(x, y, z), Cell::Water);
                }
            }
        }
    }
    w.set_water_level(Some(10)).unwrap();
    w
}

/// Hash plus counts of climbs, landings and ticks spent in water.
fn replay_hash() -> (u64, [u32; 3]) {
    let world = course();
    let params = MovementParams::AOS;
    let mut body = PlayerBody::new([20.0, 20.0, 6.0]);
    let mut seed = 0xDEAD_BEEF;
    let mut input = MoveInput::default();
    let mut seen = [0u32; 3];
    let mut hash: u64 = 0xCBF2_9CE4_8422_2325;
    let mut mix = |bits: u32| {
        for b in bits.to_le_bytes() {
            hash ^= b as u64;
            hash = hash.wrapping_mul(0x0100_0000_01B3);
        }
    };
    for i in 0..3000u32 {
        if i % 20 == 0 {
            let r = rng(&mut seed);
            input.forward = r & 1 != 0;
            input.back = r & 2 != 0 && r & 1 == 0;
            input.left = r & 4 != 0;
            input.right = r & 8 != 0 && r & 4 == 0;
            input.jump = r & 16 != 0;
            input.crouch = r & 32 != 0 && r & 64 == 0;
            input.sprint = r & 128 != 0;
            input.sneak = r & 256 != 0 && r & 512 == 0;
        }
        input.yaw = i as f32 * 0.013;
        input.pitch = ((i % 200) as f32 - 100.0) * 0.01;
        let events = tick(&world, &mut body, &input, &params);
        seen[0] += events.climbed.is_some() as u32;
        seen[1] += events.landing.is_some() as u32;
        seen[2] += world.block(BlockPos::containing(body.pos)).is_water() as u32;
        for v in body.pos.iter().chain(&body.vel) {
            mix(v.to_bits());
        }
        mix(body.crouched as u32 | (body.grounded as u32) << 1);
    }
    (hash, seen)
}

#[test]
fn scripted_run_matches_golden_hash() {
    let (hash, [climbs, landings, wet]) = replay_hash();
    assert!(
        climbs > 5 && landings > 5 && wet > 50,
        "{climbs} {landings} {wet}"
    );
    assert_eq!(hash, GOLDEN, "movement hash is {hash:#018x}");
}
