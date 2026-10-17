//! Player movement: the AoS 0.75 movement model in meters, on a fixed 1/60 s tick.
//!
//! Positions are the bottom center of the player's box, in meters; velocities are m/s.
//! Only `+ − × ÷` and `sqrt` are used on floats, plus `libm` for trigonometry, so results are
//! bit-identical on every platform.

use crate::block::Block;
use crate::coords::{BLOCK_SIZE, BlockPos};
use crate::world::World;

/// Simulation step, in seconds.
pub const TICK: f32 = 1.0 / 60.0;

/// Movement tuning values (AoS 0.75 converted to meters; see design.md).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MovementParams {
    /// Half of the box footprint (m).
    pub half_width: f32,
    pub standing_height: f32,
    pub crouched_height: f32,
    pub standing_eye: f32,
    pub crouched_eye: f32,
    /// Acceleration at speed factor 1 (m/s²).
    pub acceleration: f32,
    pub walk_factor: f32,
    pub sprint_factor: f32,
    pub sneak_factor: f32,
    pub crouch_factor: f32,
    pub air_factor: f32,
    pub swim_factor: f32,
    /// Horizontal friction constants k (1/s): `v /= 1 + k·dt`.
    pub ground_friction: f32,
    pub water_friction: f32,
    pub air_friction: f32,
    pub gravity: f32,
    /// Vertical drag constant (1/s).
    pub vertical_drag: f32,
    pub jump_speed: f32,
    pub small_step: f32,
    pub climb_step: f32,
    /// Camera ease after a climb (s).
    pub climb_ease: f32,
    pub landing_slowdown_speed: f32,
    pub fall_damage_speed: f32,
    pub fall_damage_scale: f32,
    pub swim_sink_speed: f32,
    pub swim_rise_speed: f32,
}

impl MovementParams {
    pub const AOS: MovementParams = MovementParams {
        half_width: 0.45,
        standing_height: 2.7,
        crouched_height: 1.8,
        standing_eye: 2.25,
        crouched_eye: 1.35,
        acceleration: 32.0,
        walk_factor: 1.0,
        sprint_factor: 1.3,
        sneak_factor: 0.5,
        crouch_factor: 0.3,
        air_factor: 0.1,
        swim_factor: 0.5,
        ground_friction: 4.0,
        water_friction: 6.0,
        air_friction: 1.0,
        gravity: 32.0,
        vertical_drag: 1.0,
        jump_speed: 11.52,
        small_step: 0.5,
        climb_step: 1.0,
        climb_ease: 0.25,
        landing_slowdown_speed: 7.68,
        fall_damage_speed: 18.56,
        fall_damage_scale: 4.0,
        swim_sink_speed: 1.0,
        swim_rise_speed: 2.0,
    };
}

impl Default for MovementParams {
    fn default() -> Self {
        Self::AOS
    }
}

/// One tick of player input.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct MoveInput {
    pub forward: bool,
    pub back: bool,
    pub left: bool,
    pub right: bool,
    pub jump: bool,
    pub crouch: bool,
    pub sprint: bool,
    pub sneak: bool,
    /// Aiming down sights (same speed as sneaking).
    pub aim: bool,
    /// View direction: yaw around +Z from +X (radians), pitch up from horizontal (radians).
    pub yaw: f32,
    pub pitch: f32,
}

/// The movement state of one player.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PlayerBody {
    /// Bottom center of the box (m).
    pub pos: [f32; 3],
    pub vel: [f32; 3],
    pub crouched: bool,
    pub grounded: bool,
    /// Camera still easing up after a climb: remaining offset (m, ≤ 0) and time (s).
    pub ease_offset: f32,
    pub ease_time: f32,
}

impl PlayerBody {
    pub fn new(pos: [f32; 3]) -> Self {
        Self {
            pos,
            vel: [0.0; 3],
            crouched: false,
            grounded: false,
            ease_offset: 0.0,
            ease_time: 0.0,
        }
    }

    pub fn height(&self, p: &MovementParams) -> f32 {
        if self.crouched {
            p.crouched_height
        } else {
            p.standing_height
        }
    }

    /// Camera position (m), including any climb easing.
    pub fn eye(&self, p: &MovementParams) -> [f32; 3] {
        let eye = if self.crouched {
            p.crouched_eye
        } else {
            p.standing_eye
        };
        [
            self.pos[0],
            self.pos[1],
            self.pos[2] + eye + self.ease_offset,
        ]
    }

    fn aabb(&self, p: &MovementParams) -> Aabb {
        Aabb::of_body(self.pos, p.half_width, self.height(p))
    }

    pub fn horizontal_speed(&self) -> f32 {
        (self.vel[0] * self.vel[0] + self.vel[1] * self.vel[1]).sqrt()
    }
}

/// What happened during a tick.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct TickEvents {
    pub landing: Option<Landing>,
    /// Height climbed this tick (0.5 or 1.0 m), if any.
    pub climbed: Option<f32>,
}

/// Produced every time a player touches down after being airborne.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Landing {
    /// Downward speed at impact (m/s).
    pub impact_speed: f32,
    /// Health points to remove (out of 100); applied by game rules, not by movement.
    pub fall_damage: f32,
}

/// Gap kept between the box and blocks it rests against (m).
const SKIN: f32 = 0.001;
/// Longest single collision sub-step (m); shorter than a block so nothing is skipped.
const MAX_SUBSTEP: f32 = BLOCK_SIZE * 0.5;

#[derive(Debug, Clone, Copy, PartialEq)]
struct Aabb {
    min: [f32; 3],
    max: [f32; 3],
}

impl Aabb {
    fn of_body(pos: [f32; 3], half_width: f32, height: f32) -> Self {
        Self {
            min: [pos[0] - half_width, pos[1] - half_width, pos[2]],
            max: [pos[0] + half_width, pos[1] + half_width, pos[2] + height],
        }
    }

    fn shifted(mut self, axis: usize, d: f32) -> Self {
        self.min[axis] += d;
        self.max[axis] += d;
        self
    }

    /// Range of block indices overlapped along an axis (faces touching don't count).
    fn block_range(&self, axis: usize) -> (i32, i32) {
        let lo = (self.min[axis] / BLOCK_SIZE).floor() as i32;
        let hi = (self.max[axis] / BLOCK_SIZE).ceil() as i32 - 1;
        (lo, hi)
    }

    fn solid_blocks<'w>(&self, world: &'w World) -> impl Iterator<Item = BlockPos> + 'w {
        let (x0, x1) = self.block_range(0);
        let (y0, y1) = self.block_range(1);
        let (z0, z1) = self.block_range(2);
        (z0..=z1).flat_map(move |z| {
            (y0..=y1).flat_map(move |y| {
                (x0..=x1)
                    .map(move |x| BlockPos::new(x, y, z))
                    .filter(|b| world.is_solid(*b))
            })
        })
    }

    fn collides(&self, world: &World) -> bool {
        self.solid_blocks(world).next().is_some()
    }
}

/// Move a box along one axis, stopping against solid blocks. Returns the new box and whether it
/// hit something.
fn sweep(world: &World, mut aabb: Aabb, axis: usize, delta: f32) -> (Aabb, bool) {
    let steps = (delta.abs() / MAX_SUBSTEP).ceil().max(1.0);
    let step = delta / steps;
    for _ in 0..steps as u32 {
        let candidate = aabb.shifted(axis, step);
        let blockers = candidate.solid_blocks(world);
        let face = if step > 0.0 {
            blockers
                .map(|b| index(b, axis) as f32 * BLOCK_SIZE)
                .reduce(f32::min)
        } else {
            blockers
                .map(|b| (index(b, axis) + 1) as f32 * BLOCK_SIZE)
                .reduce(f32::max)
        };
        match face {
            None => aabb = candidate,
            Some(face) => {
                let shift = if step > 0.0 {
                    (face - SKIN - aabb.max[axis]).max(0.0)
                } else {
                    (face + SKIN - aabb.min[axis]).min(0.0)
                };
                return (aabb.shifted(axis, shift), true);
            }
        }
    }
    (aabb, false)
}

fn index(b: BlockPos, axis: usize) -> i32 {
    match axis {
        0 => b.x,
        1 => b.y,
        _ => b.z,
    }
}

fn is_water_at(world: &World, point: [f32; 3]) -> bool {
    world.block(BlockPos::containing(point)) == Block::Water
}

/// Advance one player by one [`TICK`].
pub fn tick(
    world: &World,
    body: &mut PlayerBody,
    input: &MoveInput,
    p: &MovementParams,
) -> TickEvents {
    let dt = TICK;
    let mut events = TickEvents::default();

    update_crouch(world, body, input.crouch, p);

    let eye = body.eye(p);
    let submerged = is_water_at(world, eye);
    let wading = !submerged && is_water_at(world, [body.pos[0], body.pos[1], body.pos[2] + 0.05]);

    // Jumping.
    if input.jump && body.grounded && !submerged {
        body.vel[2] = p.jump_speed;
        body.grounded = false;
    }

    // Acceleration from movement keys.
    let mut factor = if submerged {
        p.swim_factor
    } else if !body.grounded {
        p.air_factor
    } else if body.crouched {
        p.crouch_factor
    } else if input.sneak || input.aim {
        p.sneak_factor
    } else if input.sprint {
        p.sprint_factor
    } else {
        p.walk_factor
    };
    if (input.forward || input.back) && (input.left || input.right) {
        factor *= core::f32::consts::FRAC_1_SQRT_2;
    }
    let a = p.acceleration * factor * dt;
    let (sy, cy) = (libm::sinf(input.yaw), libm::cosf(input.yaw));
    let cp = libm::cosf(input.pitch);
    // Forward follows the full view direction (looking up or down walks slower, as in AoS);
    // strafing is always horizontal.
    let forward = [cy * cp, sy * cp];
    let right = [sy, -cy];
    let along = (input.forward as i32 - (input.back && !input.forward) as i32) as f32;
    let side = (input.right as i32 - (input.left && !input.right) as i32) as f32;
    body.vel[0] += (forward[0] * along + right[0] * side) * a;
    body.vel[1] += (forward[1] * along + right[1] * side) * a;

    // Vertical forces.
    if submerged {
        body.vel[2] = if input.jump {
            p.swim_rise_speed
        } else {
            -p.swim_sink_speed
        };
    } else {
        body.vel[2] -= p.gravity * dt;
        body.vel[2] /= 1.0 + p.vertical_drag * dt;
    }

    // Horizontal friction.
    let k = if submerged || wading {
        p.water_friction
    } else if body.grounded {
        p.ground_friction
    } else {
        p.air_friction
    };
    body.vel[0] /= 1.0 + k * dt;
    body.vel[1] /= 1.0 + k * dt;

    let was_grounded = body.grounded;
    let falling_speed = -body.vel[2];
    move_body(world, body, p, &mut events);

    if body.grounded && !was_grounded {
        if falling_speed > p.landing_slowdown_speed {
            body.vel[0] *= 0.5;
            body.vel[1] *= 0.5;
        }
        let over = falling_speed - p.fall_damage_speed;
        events.landing = Some(Landing {
            impact_speed: falling_speed.max(0.0),
            fall_damage: if over > 0.0 {
                p.fall_damage_scale * over * over
            } else {
                0.0
            },
        });
    }

    // Camera ease after climbing.
    if body.ease_time > 0.0 {
        let remaining = (body.ease_time - dt).max(0.0);
        body.ease_offset *= remaining / body.ease_time;
        body.ease_time = remaining;
    }
    events
}

fn move_body(world: &World, body: &mut PlayerBody, p: &MovementParams, events: &mut TickEvents) {
    let dt = TICK;
    let mut aabb = body.aabb(p);

    for axis in 0..2 {
        let delta = body.vel[axis] * dt;
        if delta == 0.0 {
            continue;
        }
        let (moved, hit) = sweep(world, aabb, axis, delta);
        if !hit {
            aabb = moved;
            continue;
        }
        if events.climbed.is_none()
            && let Some((stepped, height)) = try_step(world, aabb, axis, delta, body.crouched, p)
        {
            aabb = stepped;
            events.climbed = Some(height);
            if height > p.small_step {
                body.vel[0] *= 0.5;
                body.vel[1] *= 0.5;
                body.ease_offset -= height;
                body.ease_time = p.climb_ease;
            }
            continue;
        }
        aabb = moved;
        body.vel[axis] = 0.0;
    }

    let (moved, hit) = sweep(world, aabb, 2, body.vel[2] * dt);
    aabb = moved;
    body.grounded = false;
    if hit {
        if body.vel[2] <= 0.0 {
            body.grounded = true;
        }
        body.vel[2] = 0.0;
    }
    body.pos = [
        (aabb.min[0] + aabb.max[0]) * 0.5,
        (aabb.min[1] + aabb.max[1]) * 0.5,
        aabb.min[2],
    ];
}

/// Try to step up onto a ledge while moving `delta` along `axis`.
fn try_step(
    world: &World,
    aabb: Aabb,
    axis: usize,
    delta: f32,
    crouched: bool,
    p: &MovementParams,
) -> Option<(Aabb, f32)> {
    let heights = [p.small_step, p.climb_step];
    let allowed = if crouched {
        &heights[..1]
    } else {
        &heights[..]
    };
    for &height in allowed {
        let raised = aabb.shifted(2, height);
        if raised.collides(world) {
            continue;
        }
        let (moved, hit) = sweep(world, raised, axis, delta);
        if !hit {
            return Some((moved, height));
        }
    }
    None
}

fn update_crouch(world: &World, body: &mut PlayerBody, want_crouch: bool, p: &MovementParams) {
    let difference = p.standing_height - p.crouched_height;
    if want_crouch && !body.crouched {
        body.crouched = true;
        if !body.grounded {
            // In the air the legs pull up; the top of the box stays put.
            body.pos[2] += difference;
        }
    } else if !want_crouch && body.crouched {
        let standing = |pos: [f32; 3]| Aabb::of_body(pos, p.half_width, p.standing_height);
        let lowered = [body.pos[0], body.pos[1], body.pos[2] - difference];
        if !body.grounded && !standing(lowered).collides(world) {
            body.pos = lowered;
            body.crouched = false;
        } else if !standing(body.pos).collides(world) {
            body.crouched = false;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::block::Cell;
    use crate::world::WorldSize;
    #[cfg(target_arch = "wasm32")]
    use wasm_bindgen_test::wasm_bindgen_test as test;

    const P: MovementParams = MovementParams::AOS;
    /// Ground surface in tests: blocks up to z = 3 are solid, so the floor top is 2.0 m.
    const GROUND: f32 = 2.0;

    fn flat_world() -> World {
        let mut w = World::new(WorldSize::new(256, 256, 64)).unwrap();
        fill(&mut w, (0, 0, 2), (255, 255, 3), Cell::DIRT);
        w
    }

    fn fill(w: &mut World, from: (i32, i32, i32), to: (i32, i32, i32), cell: Cell) {
        for x in from.0..=to.0 {
            for y in from.1..=to.1 {
                for z in from.2..=to.2 {
                    w.set_cell_raw(BlockPos::new(x, y, z), cell);
                }
            }
        }
    }

    fn standing_at(x: f32, y: f32) -> PlayerBody {
        let mut b = PlayerBody::new([x, y, GROUND + SKIN]);
        b.grounded = true;
        b
    }

    fn run(
        world: &World,
        body: &mut PlayerBody,
        input: MoveInput,
        seconds: f32,
    ) -> Vec<TickEvents> {
        (0..(seconds / TICK).round() as usize)
            .map(|_| tick(world, body, &input, &P))
            .collect()
    }

    fn forward() -> MoveInput {
        MoveInput {
            forward: true,
            ..Default::default()
        }
    }

    fn assert_near(actual: f32, expected: f32, tolerance: f32) {
        assert!(
            (actual - expected).abs() <= tolerance,
            "{actual} is not within {tolerance} of {expected}"
        );
    }

    #[test]
    fn walk_speed_settles_at_8() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        run(&w, &mut b, forward(), 3.0);
        assert_near(b.horizontal_speed(), 8.0, 0.08);
        assert!(b.grounded);
    }

    #[test]
    fn sprint_speed() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        run(
            &w,
            &mut b,
            MoveInput {
                sprint: true,
                ..forward()
            },
            3.0,
        );
        assert_near(b.horizontal_speed(), 10.4, 0.104);
    }

    #[test]
    fn sneak_and_crouch_speeds() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        run(
            &w,
            &mut b,
            MoveInput {
                sneak: true,
                ..forward()
            },
            3.0,
        );
        assert_near(b.horizontal_speed(), 4.0, 0.04);
        let mut b = standing_at(10.0, 16.0);
        run(
            &w,
            &mut b,
            MoveInput {
                crouch: true,
                sprint: true,
                ..forward()
            },
            3.0,
        );
        assert_near(b.horizontal_speed(), 2.4, 0.024);
    }

    #[test]
    fn diagonal_is_not_faster() {
        let w = flat_world();
        let mut b = standing_at(10.0, 64.0);
        run(
            &w,
            &mut b,
            MoveInput {
                right: true,
                ..forward()
            },
            3.0,
        );
        assert_near(b.horizontal_speed(), 8.0, 0.08);
    }

    #[test]
    fn little_control_in_the_air() {
        let w = flat_world();
        let mut ground = standing_at(10.0, 16.0);
        let mut air = PlayerBody::new([10.0, 16.0, 20.0]);
        let strafe = MoveInput {
            right: true,
            ..Default::default()
        };
        tick(&w, &mut ground, &strafe, &P);
        tick(&w, &mut air, &strafe, &P);
        let ratio = air.horizontal_speed() / ground.horizontal_speed();
        // Same acceleration ×0.1; the friction step differs slightly (k = 1 vs 4).
        assert_near(ratio, 0.1 * (1.0 + 4.0 * TICK) / (1.0 + TICK), 1e-4);
    }

    #[test]
    fn terminal_speed() {
        let w = World::new(WorldSize::new(32, 32, 32)).unwrap();
        let mut b = PlayerBody::new([8.0, 8.0, 1.0e6]);
        run(&w, &mut b, MoveInput::default(), 10.0);
        assert_near(-b.vel[2], 32.0, 0.32);
    }

    #[test]
    fn jump_height() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        let mut peak = 0.0f32;
        let mut input = MoveInput {
            jump: true,
            ..Default::default()
        };
        for _ in 0..120 {
            tick(&w, &mut b, &input, &P);
            input.jump = false;
            peak = peak.max(b.pos[2] - GROUND);
        }
        assert!((1.55..=1.65).contains(&peak), "peak {peak}");
        assert!(b.grounded);
    }

    #[test]
    fn no_jumping_in_mid_air() {
        let w = flat_world();
        let mut b = PlayerBody::new([10.0, 16.0, 20.0]);
        b.vel[2] = -5.0;
        tick(
            &w,
            &mut b,
            &MoveInput {
                jump: true,
                ..Default::default()
            },
            &P,
        );
        assert!(b.vel[2] < -5.0);
    }

    #[test]
    fn walking_into_a_wall() {
        let mut w = flat_world();
        fill(&mut w, (40, 0, 4), (41, 255, 20), Cell::DIRT); // wall face at x = 20 m
        let mut b = standing_at(15.0, 16.0);
        run(&w, &mut b, forward(), 3.0);
        assert_near(b.pos[0] + P.half_width, 20.0, 0.01);
        assert!(!b.aabb(&P).collides(&w));
        assert_eq!(b.vel[0], 0.0);
    }

    #[test]
    fn fitting_through_a_gap() {
        let mut w = flat_world();
        // Wall at x = 20..21 m with an opening 1.0 m wide (y 8..9 m) and 3.0 m tall.
        fill(&mut w, (40, 0, 4), (41, 255, 20), Cell::DIRT);
        fill(&mut w, (40, 16, 4), (41, 17, 9), Cell::Air);
        let mut b = standing_at(15.0, 8.5);
        run(&w, &mut b, forward(), 2.0);
        assert!(b.pos[0] > 21.0, "x = {}", b.pos[0]);
    }

    #[test]
    fn eye_height() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        assert_near(b.eye(&P)[2] - GROUND, 2.25, 0.01);
        tick(
            &w,
            &mut b,
            &MoveInput {
                crouch: true,
                ..Default::default()
            },
            &P,
        );
        assert_near(b.eye(&P)[2] - GROUND, 1.35, 0.01);
    }

    #[test]
    fn crouched_player_climbs_one_block() {
        let mut w = flat_world();
        fill(&mut w, (40, 0, 4), (60, 255, 4), Cell::DIRT); // 0.5 m ledge at x = 20 m
        let mut b = standing_at(14.0, 16.0);
        let input = MoveInput {
            crouch: true,
            ..forward()
        };
        let mut climbed = None;
        for _ in 0..600 {
            let before = b.horizontal_speed();
            if let Some(h) = tick(&w, &mut b, &input, &P).climbed {
                climbed = Some((h, before, b.horizontal_speed()));
                break;
            }
        }
        let (height, before, after) = climbed.expect("should climb");
        assert_eq!(height, 0.5);
        assert_near(after, before, 0.05);
        run(&w, &mut b, input, 1.0);
        assert!(b.pos[0] > 20.5);
        assert_near(b.pos[2], GROUND + 0.5, 0.01);
    }

    #[test]
    fn standing_player_climbs_two_blocks() {
        let mut w = flat_world();
        fill(&mut w, (40, 0, 4), (60, 255, 5), Cell::DIRT); // 1.0 m ledge
        let mut b = standing_at(16.0, 16.0);
        let mut climbed = None;
        for _ in 0..240 {
            let before = b.horizontal_speed();
            let e = tick(&w, &mut b, &forward(), &P);
            if let Some(h) = e.climbed {
                climbed = Some((h, before, b.horizontal_speed()));
                break;
            }
        }
        let (height, before, after) = climbed.expect("should climb");
        assert_eq!(height, 1.0);
        assert!(after < before * 0.55, "{before} → {after}");
        assert!(b.ease_offset < 0.0);
        run(&w, &mut b, forward(), 1.0);
        assert_near(b.pos[2], GROUND + 1.0, 0.01);
        assert_eq!(b.ease_offset, 0.0);
    }

    #[test]
    fn crouched_player_is_blocked_by_two_blocks() {
        let mut w = flat_world();
        fill(&mut w, (40, 0, 4), (60, 255, 5), Cell::DIRT);
        let mut b = standing_at(16.0, 16.0);
        run(
            &w,
            &mut b,
            MoveInput {
                crouch: true,
                ..forward()
            },
            4.0,
        );
        assert!(b.pos[0] < 20.0);
        assert_near(b.pos[2], GROUND, 0.01);
    }

    #[test]
    fn ledge_too_high() {
        let mut w = flat_world();
        fill(&mut w, (40, 0, 4), (60, 255, 6), Cell::DIRT); // 1.5 m
        let mut b = standing_at(16.0, 16.0);
        run(&w, &mut b, forward(), 3.0);
        assert!(b.pos[0] < 20.0);
        assert_near(b.pos[2], GROUND, 0.01);
    }

    #[test]
    fn cannot_stand_under_a_low_ceiling() {
        let mut w = flat_world();
        fill(&mut w, (0, 0, 8), (255, 255, 8), Cell::DIRT); // ceiling 2.0 m above the floor
        let mut b = standing_at(10.0, 16.0);
        tick(
            &w,
            &mut b,
            &MoveInput {
                crouch: true,
                ..Default::default()
            },
            &P,
        );
        run(&w, &mut b, MoveInput::default(), 0.5);
        assert!(b.crouched);
        fill(&mut w, (0, 0, 8), (255, 255, 8), Cell::Air);
        tick(&w, &mut b, &MoveInput::default(), &P);
        assert!(!b.crouched);
    }

    #[test]
    fn crouch_jump_reaches_higher() {
        // Plain jump: feet peak ≈ 1.6 m. Crouch-jump: legs pull up 0.9 m in the air.
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        let mut peak = 0.0f32;
        let mut input = MoveInput {
            jump: true,
            ..Default::default()
        };
        for i in 0..100 {
            input.crouch = i >= 5;
            tick(&w, &mut b, &input, &P);
            input.jump = false;
            peak = peak.max(b.pos[2] - GROUND);
        }
        assert!(peak > 2.4, "crouch-jump feet peak {peak}");
        // Releasing crouch in the air extends the legs downward; the top stays put.
        let mut b = PlayerBody::new([10.0, 16.0, 10.0]);
        b.crouched = true;
        let top = b.pos[2] + P.crouched_height;
        tick(&w, &mut b, &MoveInput::default(), &P);
        assert!(!b.crouched);
        assert_near(b.pos[2] + P.standing_height, top + b.vel[2] * TICK, 0.01);
    }

    fn drop_from(height: f32, running: bool) -> (Landing, PlayerBody, f32) {
        let w = flat_world();
        let mut b = PlayerBody::new([10.0, 16.0, GROUND + height]);
        if running {
            b.vel[0] = 8.0;
        }
        for _ in 0..600 {
            let speed = b.horizontal_speed();
            let e = tick(&w, &mut b, &MoveInput::default(), &P);
            if let Some(landing) = e.landing {
                return (landing, b, speed);
            }
        }
        panic!("never landed");
    }

    #[test]
    fn hard_landing_slows_you() {
        let (landing, b, before) = drop_from(3.0, true);
        assert!(landing.impact_speed > P.landing_slowdown_speed);
        assert!(b.horizontal_speed() < before * 0.55);
    }

    #[test]
    fn short_drop_is_harmless() {
        assert_eq!(drop_from(8.0, false).0.fall_damage, 0.0);
    }

    #[test]
    fn long_drop_hurts() {
        let damage = drop_from(15.0, false).0.fall_damage;
        assert!((35.0..=45.0).contains(&damage), "damage {damage}");
    }

    fn lake() -> World {
        let mut w = flat_world();
        // Water from 2.0 m up to 6.0 m (z 4..=11), 4 m deep.
        fill(&mut w, (0, 0, 4), (255, 255, 11), Cell::Water);
        w.set_water_level(Some(11)).unwrap();
        w
    }

    #[test]
    fn swimming_up() {
        let w = lake();
        let mut b = PlayerBody::new([10.0, 16.0, GROUND + 0.1]);
        let input = MoveInput {
            jump: true,
            ..Default::default()
        };
        tick(&w, &mut b, &input, &P);
        assert_eq!(b.vel[2], 2.0);
        let mut ticks = 0;
        while is_water_at(&w, b.eye(&P)) {
            tick(&w, &mut b, &input, &P);
            ticks += 1;
            assert!(ticks < 600);
        }
        assert!(b.eye(&P)[2] >= 6.0);
    }

    #[test]
    fn sinking_and_no_drowning() {
        let w = lake();
        let mut b = PlayerBody::new([10.0, 16.0, 3.0]);
        tick(&w, &mut b, &MoveInput::default(), &P);
        assert_eq!(b.vel[2], -1.0);
        // Five minutes underwater: movement never reports damage.
        let events = run(&w, &mut b, MoveInput::default(), 300.0);
        assert!(
            events
                .iter()
                .all(|e| e.landing.is_none_or(|l| l.fall_damage == 0.0))
        );
    }

    #[test]
    fn wading_is_slower() {
        let mut w = flat_world();
        fill(&mut w, (0, 0, 4), (255, 255, 5), Cell::Water); // 1 m deep: waist-deep
        let mut b = standing_at(10.0, 16.0);
        run(&w, &mut b, forward(), 3.0);
        assert!(
            b.horizontal_speed() < 8.0 * 0.75,
            "{}",
            b.horizontal_speed()
        );
    }

    #[test]
    fn looking_down_walks_slower() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        run(
            &w,
            &mut b,
            MoveInput {
                pitch: -1.0,
                ..forward()
            },
            3.0,
        );
        assert_near(b.horizontal_speed(), 8.0 * libm::cosf(1.0), 0.05);
    }

    #[test]
    fn standing_still_stays_put() {
        let w = flat_world();
        let mut b = standing_at(10.0, 16.0);
        run(&w, &mut b, MoveInput::default(), 2.0);
        assert_eq!([b.pos[0], b.pos[1]], [10.0, 16.0]);
        assert_near(b.pos[2], GROUND, 0.002);
        assert!(b.grounded);
    }
}
