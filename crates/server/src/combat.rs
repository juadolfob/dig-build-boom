//! Resolving tool actions on the server: shots (with lag compensation), spade swings, column
//! digging, block placement, block damage and colour picking.

use webspades_proto::{KillCause, PlayerId, ServerMsg};
use webspades_sim::building::{aligned_cube, block_overlaps, dig_column};
use webspades_sim::movement::MovementParams;
use webspades_sim::ray::{self, Hit, Zone, cast_blocks, first_hit, hit_zone, view_direction};
use webspades_sim::tools::{ToolAction, pellet_direction, rules};
use webspades_sim::world::FLOOR_LAYERS;
use webspades_sim::{Block, BlockPos, Rgb};

use crate::game::{Game, Life, MAX_REWIND};

/// A player's collision box at a position.
pub(crate) fn player_box(
    pos: [f32; 3],
    crouched: bool,
    p: &MovementParams,
) -> ([f32; 3], [f32; 3]) {
    let h = if crouched {
        p.crouched_height
    } else {
        p.standing_height
    };
    (
        [pos[0] - p.half_width, pos[1] - p.half_width, pos[2]],
        [pos[0] + p.half_width, pos[1] + p.half_width, pos[2] + h],
    )
}

/// Eye position and view direction of a living player.
fn aim(g: &Game, pid: PlayerId) -> Option<([f32; 3], [f32; 3])> {
    let p = g.players.get(&pid).filter(|p| p.alive())?;
    Some((
        p.body.eye(&g.params),
        view_direction(p.input.yaw, p.input.pitch),
    ))
}

/// Enemy boxes as they were at the (clamped) tick the shooter was seeing.
fn rewound_enemies(
    g: &Game,
    shooter: PlayerId,
    view_tick: u32,
) -> Vec<(PlayerId, [f32; 3], [f32; 3])> {
    let Some(team) = g.players.get(&shooter).map(|p| p.team) else {
        return Vec::new();
    };
    let at = view_tick.clamp(g.tick.saturating_sub(MAX_REWIND), g.tick);
    g.players
        .iter()
        .filter(|(id, p)| **id != shooter && p.alive() && p.team != team)
        .map(|(id, p)| {
            let past = p.at(at);
            let (min, max) = player_box(past.pos, past.crouched, &g.params);
            (*id, min, max)
        })
        .collect()
}

fn end_protection(g: &mut Game, pid: PlayerId) {
    if let Some(p) = g.players.get_mut(&pid)
        && let Life::Alive {
            protected_until, ..
        } = &mut p.life
    {
        *protected_until = 0;
    }
}

/// The zone a shot hit on a (possibly rewound) target.
fn zone_of(
    g: &Game,
    target: PlayerId,
    view_tick: u32,
    origin: [f32; 3],
    dir: [f32; 3],
    point: [f32; 3],
) -> Zone {
    let at = view_tick.clamp(g.tick.saturating_sub(MAX_REWIND), g.tick);
    let past = g.players[&target].at(at);
    let height = if past.crouched {
        g.params.crouched_height
    } else {
        g.params.standing_height
    };
    hit_zone(past.pos, height, past.yaw, origin, dir, point)
}

pub(crate) fn act(g: &mut Game, pid: PlayerId, seq: u32, view_tick: u32, action: ToolAction) {
    match action {
        ToolAction::Fire => fire(g, pid, seq, view_tick),
        ToolAction::Swing => swing(g, pid, view_tick),
        ToolAction::DigColumn => dig(g, pid),
        ToolAction::Place { fine } => place(g, pid, fine),
    }
}

fn fire(g: &mut Game, pid: PlayerId, seq: u32, view_tick: u32) {
    end_protection(g, pid);
    let Some((eye, view)) = aim(g, pid) else {
        return;
    };
    let p = &g.players[&pid];
    let (spec, weapon, aiming, crouched, conn) = (
        p.tools.spec(),
        p.tools.weapon,
        p.input.aim,
        p.body.crouched,
        p.conn,
    );
    let directions: Vec<[f32; 3]> = (0..spec.pellets)
        .map(|i| pellet_direction(view, &spec, aiming, crouched, pid, seq, i))
        .collect();
    for dir in &directions {
        let targets = rewound_enemies(g, pid, view_tick);
        match first_hit(&g.world, eye, *dir, rules::BULLET_RANGE, targets) {
            Some(Hit::Target { id, point, .. }) => {
                let zone = zone_of(g, id, view_tick, eye, *dir, point);
                let cause = if zone == Zone::Head {
                    KillCause::Headshot(weapon.to_u8())
                } else {
                    KillCause::Weapon(weapon.to_u8())
                };
                g.hurt(id, spec.damage_for(zone), Some(pid), cause, Some(eye));
            }
            Some(Hit::Block(b)) => {
                damage_block(g, b.pos, spec.block_damage);
            }
            None => {}
        }
    }
    g.broadcast_except(
        &ServerMsg::Shot {
            shooter: pid,
            origin: eye,
            directions,
        },
        Some(conn),
    );
}

fn swing(g: &mut Game, pid: PlayerId, view_tick: u32) {
    end_protection(g, pid);
    let Some((eye, view)) = aim(g, pid) else {
        return;
    };
    let targets = rewound_enemies(g, pid, view_tick);
    match first_hit(&g.world, eye, view, rules::SPADE_REACH, targets) {
        Some(Hit::Target { id, .. }) => g.hurt(
            id,
            rules::SPADE_PLAYER_DAMAGE,
            Some(pid),
            KillCause::Spade,
            Some(eye),
        ),
        Some(Hit::Block(b)) => {
            if damage_block(g, b.pos, rules::SPADE_BLOCK_DAMAGE)
                && let Some(p) = g.players.get_mut(&pid)
            {
                p.tools.refund_blocks(1);
            }
        }
        None => {}
    }
}

fn dig(g: &mut Game, pid: PlayerId) {
    let Some((eye, view)) = aim(g, pid) else {
        return;
    };
    let Some(hit) = cast_blocks(&g.world, eye, view, rules::SPADE_REACH) else {
        return;
    };
    let mut removed = 0u16;
    for cell in dig_column(hit.pos) {
        if cell.z >= FLOOR_LAYERS && g.world.is_solid(cell) && g.edit_block(cell, None).is_ok() {
            removed += 1;
        }
    }
    if let Some(p) = g.players.get_mut(&pid) {
        p.tools.refund_blocks(removed);
    }
}

fn place(g: &mut Game, pid: PlayerId, fine: bool) {
    let Some((eye, view)) = aim(g, pid) else {
        return;
    };
    let Some(hit) = cast_blocks(&g.world, eye, view, rules::BUILD_REACH) else {
        return;
    };
    let target = hit.in_front();
    let candidates: Vec<BlockPos> = if fine {
        vec![target]
    } else {
        aligned_cube(target).to_vec()
    };
    let size = g.world.size();
    if candidates.iter().any(|c| !size.contains(*c)) {
        return;
    }
    let cells: Vec<BlockPos> = candidates
        .into_iter()
        .filter(|c| c.z >= FLOOR_LAYERS && !g.world.is_solid(*c))
        .collect();
    if cells.is_empty() {
        return;
    }
    let blocked = g.players.values().filter(|p| p.alive()).any(|p| {
        let (min, max) = player_box(p.body.pos, p.body.crouched, &g.params);
        cells.iter().any(|c| block_overlaps(*c, min, max))
    });
    let p = &g.players[&pid];
    let cost = cells.len() as u16;
    if blocked || p.tools.blocks < cost {
        return;
    }
    let colour = Rgb::from_hex(p.tools.colour);
    for cell in &cells {
        let _ = g.edit_block(*cell, Some(colour));
    }
    if let Some(p) = g.players.get_mut(&pid) {
        p.tools.blocks -= cost;
    }
}

/// Add damage to a block. Returns whether it broke.
pub(crate) fn damage_block(g: &mut Game, pos: BlockPos, amount: u8) -> bool {
    if pos.z < FLOOR_LAYERS || !g.world.is_solid(pos) {
        return false;
    }
    let tick = g.tick;
    let entry = g.block_damage.entry(pos).or_insert((0, tick));
    if tick.wrapping_sub(entry.1) >= rules::BLOCK_HEAL {
        entry.0 = 0;
    }
    entry.0 = entry.0.saturating_add(amount).min(rules::BLOCK_HEALTH);
    entry.1 = tick;
    let damage = entry.0;
    if damage >= rules::BLOCK_HEALTH {
        return g.edit_block(pos, None).is_ok();
    }
    g.broadcast(&ServerMsg::BlockDamage {
        pos: [pos.x as u16, pos.y as u16, pos.z as u16],
        damage,
    });
    false
}

pub(crate) fn pick_colour(g: &mut Game, pid: PlayerId) {
    let Some((eye, view)) = aim(g, pid) else {
        return;
    };
    let Some(hit) = ray::cast_blocks(&g.world, eye, view, rules::BUILD_REACH) else {
        return;
    };
    if let Block::Solid(c) = g.world.block(hit.pos)
        && let Some(p) = g.players.get_mut(&pid)
    {
        p.tools.colour = c.to_hex();
    }
}
