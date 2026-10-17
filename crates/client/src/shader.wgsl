// World rendering: chunks (opaque and water), player boxes, and the final upscale blit.

struct Globals {
    view_proj: mat4x4<f32>,
    // xyz camera position (m)
    camera: vec4<f32>,
    // rgb fog colour, w = distance at which fog is complete (m)
    fog: vec4<f32>,
    // x = view distance (m), y = 1 when underwater, z = water alpha
    params: vec4<f32>,
};

@group(0) @binding(0) var<uniform> g: Globals;

const BLOCK: f32 = 0.5;
const WATER_TINT: vec3<f32> = vec3<f32>(0.16, 0.36, 0.55);

struct VOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) colour: vec4<f32>,
    @location(1) world: vec3<f32>,
};

fn face_shade(face: u32) -> f32 {
    // +X, −X, +Y, −Y, top, bottom: fixed per-face brightness, AoS style.
    var shades = array<f32, 6>(0.85, 0.85, 0.72, 0.72, 1.0, 0.5);
    return shades[min(face, 5u)];
}

// How far each quad corner is pushed outward (m). Merged quads of different sizes meet at
// T-junctions, where rounding leaves pixel-wide cracks; a tiny overlap hides them.
const CRACK_OVERLAP: f32 = 0.002;

fn axis_vector(axis: u32) -> vec3<f32> {
    var axes = array<vec3<f32>, 3>(vec3<f32>(1.0, 0.0, 0.0), vec3<f32>(0.0, 1.0, 0.0), vec3<f32>(0.0, 0.0, 1.0));
    return axes[axis % 3u];
}

@vertex
fn vs_chunk(
    @location(0) p: vec4<u32>,
    @location(1) colour: vec4<f32>,
    @location(2) origin: vec3<f32>,
) -> VOut {
    var out: VOut;
    // Face 0–1 lie across X, 2–3 across Y, 4–5 across Z; the quad spans the other two axes.
    let axis = min(p.w, 5u) / 2u;
    let outward = u32(round(colour.a * 255.0));
    let su = select(-1.0, 1.0, (outward & 1u) != 0u);
    let sv = select(-1.0, 1.0, (outward & 2u) != 0u);
    let grow = (axis_vector(axis + 1u) * su + axis_vector(axis + 2u) * sv) * CRACK_OVERLAP;
    let world = origin + vec3<f32>(p.xyz) * BLOCK + grow;
    out.world = world;
    out.clip = g.view_proj * vec4<f32>(world, 1.0);
    out.colour = vec4<f32>(colour.rgb * face_shade(p.w), 1.0);
    return out;
}

fn apply_fog(colour: vec3<f32>, world: vec3<f32>) -> vec3<f32> {
    let horizontal = distance(world.xy, g.camera.xy);
    var d = horizontal;
    if (g.params.y > 0.5) {
        d = distance(world, g.camera.xyz);
    }
    let f = clamp(d / g.fog.w, 0.0, 1.0);
    return mix(colour, g.fog.rgb, f);
}

fn outside_view(world: vec3<f32>) -> bool {
    return distance(world.xy, g.camera.xy) > g.params.x;
}

@fragment
fn fs_opaque(in: VOut) -> @location(0) vec4<f32> {
    if (outside_view(in.world)) {
        discard;
    }
    return vec4<f32>(apply_fog(in.colour.rgb, in.world), 1.0);
}

@fragment
fn fs_water(in: VOut) -> @location(0) vec4<f32> {
    if (outside_view(in.world)) {
        discard;
    }
    let shaded = WATER_TINT * (0.75 + 0.25 * in.colour.r);
    return vec4<f32>(apply_fog(shaded, in.world), g.params.z);
}

// Player boxes: a unit cube scaled and placed per instance.
@vertex
fn vs_box(
    @location(0) corner: vec3<f32>,
    @location(1) normal_shade: f32,
    @location(2) base: vec3<f32>,
    @location(3) size: vec3<f32>,
    @location(4) colour: vec4<f32>,
) -> VOut {
    var out: VOut;
    let world = base + corner * size;
    out.world = world;
    out.clip = g.view_proj * vec4<f32>(world, 1.0);
    out.colour = vec4<f32>(colour.rgb * normal_shade, 1.0);
    return out;
}

// Lines (tracers, placement preview): world-space segments with their own colour and alpha.
struct LineOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) colour: vec4<f32>,
};

@vertex
fn vs_line(@location(0) pos: vec3<f32>, @location(1) colour: vec4<f32>) -> LineOut {
    var out: LineOut;
    out.clip = g.view_proj * vec4<f32>(pos, 1.0);
    out.colour = colour;
    return out;
}

@fragment
fn fs_line(in: LineOut) -> @location(0) vec4<f32> {
    return in.colour;
}
