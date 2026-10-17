//! GPU rendering with wgpu: chunk meshes, water, player boxes, fog, and resolution scaling.

use std::collections::BTreeMap;

use bytemuck::{Pod, Zeroable};
use glam::Vec3;
use webspades_sim::coords::{BLOCK_SIZE, CHUNK_SIZE, ChunkPos};
use wgpu::util::DeviceExt;

use crate::mesh::{ChunkMesh, Vertex};

/// Horizontal view distance (m).
pub const VIEW_DISTANCE: f32 = 128.0;
/// Fog distance underwater (m).
pub const UNDERWATER_FOG: f32 = 16.0;
/// Water surface opacity (spec: 60–80%).
pub const WATER_ALPHA: f32 = 0.7;
const DEPTH_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Depth32Float;
const MIN_SCALE: f32 = 0.5;

#[repr(C)]
#[derive(Debug, Clone, Copy, Pod, Zeroable)]
struct Globals {
    view_proj: [[f32; 4]; 4],
    camera: [f32; 4],
    fog: [f32; 4],
    params: [f32; 4],
}

#[repr(C)]
#[derive(Debug, Clone, Copy, Pod, Zeroable)]
struct BoxVertex {
    corner: [f32; 3],
    shade: f32,
}

/// One player box to draw.
#[repr(C)]
#[derive(Debug, Clone, Copy, Pod, Zeroable)]
pub struct BoxInstance {
    /// Bottom-center-aligned: the box spans `base .. base + size` after centering in x/y.
    pub base: [f32; 3],
    pub size: [f32; 3],
    pub colour: [f32; 4],
}

/// One end of a line segment.
#[repr(C)]
#[derive(Debug, Clone, Copy, Pod, Zeroable)]
pub struct LineVertex {
    pub pos: [f32; 3],
    pub colour: [f32; 4],
}

/// What to draw this frame.
#[derive(Debug, Clone)]
pub struct Frame {
    pub eye: Vec3,
    pub yaw: f32,
    pub pitch: f32,
    pub fov_degrees: f32,
    pub fog_rgb: u32,
    pub underwater: bool,
    pub boxes: Vec<BoxInstance>,
    /// World-space line segments (pairs of vertices).
    pub lines: Vec<LineVertex>,
    /// Boxes in camera space (x forward, y left, z up), drawn on top: the held tool.
    pub view_boxes: Vec<BoxInstance>,
}

#[derive(Debug)]
struct GpuChunk {
    origin: wgpu::Buffer,
    opaque: Option<(wgpu::Buffer, wgpu::Buffer, u32)>,
    water: Option<(wgpu::Buffer, wgpu::Buffer, u32)>,
}

#[derive(Debug)]
struct Target {
    colour: wgpu::Texture,
    depth: wgpu::Texture,
    blit_group: wgpu::BindGroup,
    size: (u32, u32),
}

/// Adjusts the internal render scale to keep the frame rate up.
#[derive(Debug)]
pub struct ScaleController {
    pub scale: f32,
    avg: f32,
    since_change: f32,
}

impl Default for ScaleController {
    fn default() -> Self {
        Self {
            scale: 1.0,
            avg: 1.0 / 60.0,
            since_change: 0.0,
        }
    }
}

impl ScaleController {
    /// Feed one frame time (s). Lowers the scale (never below 50%) when frames are slower than
    /// the target and raises it again when there is headroom.
    pub fn update(&mut self, frame_time: f32, target: f32, enabled: bool) {
        if !enabled {
            self.scale = 1.0;
            return;
        }
        self.avg += (frame_time.min(0.25) - self.avg) * 0.1;
        self.since_change += frame_time;
        if self.since_change < 0.5 {
            return;
        }
        if self.avg > target * 1.1 && self.scale > MIN_SCALE {
            self.scale = (self.scale - 0.05).max(MIN_SCALE);
            self.since_change = 0.0;
        } else if self.avg < target * 0.8 && self.scale < 1.0 {
            self.scale = (self.scale + 0.025).min(1.0);
            self.since_change = 0.0;
        }
    }
}

pub struct Renderer {
    pub device: wgpu::Device,
    pub queue: wgpu::Queue,
    pub surface: wgpu::Surface<'static>,
    pub config: wgpu::SurfaceConfiguration,
    pub egui: egui_wgpu::Renderer,
    pub scaler: ScaleController,
    pub backend: String,
    globals: wgpu::Buffer,
    globals_group: wgpu::BindGroup,
    opaque_pipeline: wgpu::RenderPipeline,
    water_pipeline: wgpu::RenderPipeline,
    box_pipeline: wgpu::RenderPipeline,
    line_pipeline: wgpu::RenderPipeline,
    view_globals: wgpu::Buffer,
    view_globals_group: wgpu::BindGroup,
    blit_pipeline: wgpu::RenderPipeline,
    blit_layout: wgpu::BindGroupLayout,
    sampler: wgpu::Sampler,
    cube: wgpu::Buffer,
    chunks: BTreeMap<ChunkPos, GpuChunk>,
    target: Option<Target>,
    present_modes: Vec<wgpu::PresentMode>,
}

impl std::fmt::Debug for Renderer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Renderer")
            .field("backend", &self.backend)
            .field("chunks", &self.chunks.len())
            .finish_non_exhaustive()
    }
}

/// The unit cube centred on x/y and standing on z = 0, with per-face shading.
fn cube_vertices() -> Vec<BoxVertex> {
    // Normal, u axis, v axis, brightness.
    type Face = ([f32; 3], [f32; 3], [f32; 3], f32);
    let faces: [Face; 6] = [
        ([1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], 0.85),
        ([-1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0], 0.85),
        ([0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [1.0, 0.0, 0.0], 0.72),
        ([0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0], 0.72),
        ([0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0], 1.0),
        ([0.0, 0.0, -1.0], [0.0, 1.0, 0.0], [1.0, 0.0, 0.0], 0.5),
    ];
    let mut out = Vec::new();
    for (n, u, v, shade) in faces {
        let c = |a: f32, b: f32| {
            let p: [f32; 3] = std::array::from_fn(|i| n[i] * 0.5 + u[i] * a + v[i] * b);
            BoxVertex {
                corner: [p[0], p[1], p[2] + 0.5],
                shade,
            }
        };
        let (p00, p10, p11, p01) = (c(-0.5, -0.5), c(0.5, -0.5), c(0.5, 0.5), c(-0.5, 0.5));
        out.extend([p00, p10, p11, p00, p11, p01]);
    }
    out
}

impl Renderer {
    pub async fn new(
        window: std::sync::Arc<winit::window::Window>,
        width: u32,
        height: u32,
    ) -> Result<Self, String> {
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
            backends: wgpu::Backends::all(),
            ..wgpu::InstanceDescriptor::new_without_display_handle()
        });
        let surface = instance
            .create_surface(window)
            .map_err(|e| format!("cannot create a drawing surface: {e}"))?;
        let adapter = instance
            .request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                compatible_surface: Some(&surface),
                force_fallback_adapter: false,
                apply_limit_buckets: false,
            })
            .await
            .map_err(|e| format!("no compatible graphics adapter (WebGPU or WebGL2): {e}"))?;
        let backend = format!("{:?}", adapter.get_info().backend);
        let (device, queue) = adapter
            .request_device(&wgpu::DeviceDescriptor {
                label: Some("webspades"),
                required_features: wgpu::Features::empty(),
                required_limits: wgpu::Limits::downlevel_webgl2_defaults()
                    .using_resolution(adapter.limits()),
                ..Default::default()
            })
            .await
            .map_err(|e| format!("cannot open the graphics device: {e}"))?;

        let caps = surface.get_capabilities(&adapter);
        let format = caps
            .formats
            .iter()
            .copied()
            .find(|f| !f.is_srgb())
            .unwrap_or(caps.formats[0]);
        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            width: width.max(1),
            height: height.max(1),
            present_mode: wgpu::PresentMode::Fifo,
            desired_maximum_frame_latency: 2,
            alpha_mode: caps.alpha_modes[0],
            view_formats: vec![],
            ..surface
                .get_default_config(&adapter, width.max(1), height.max(1))
                .expect("surface is supported by the adapter")
        };
        surface.configure(&device, &config);

        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("world"),
            source: wgpu::ShaderSource::Wgsl(include_str!("shader.wgsl").into()),
        });
        let blit_shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("blit"),
            source: wgpu::ShaderSource::Wgsl(include_str!("blit.wgsl").into()),
        });

        let globals = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("globals"),
            size: std::mem::size_of::<Globals>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let globals_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("globals"),
            entries: &[wgpu::BindGroupLayoutEntry {
                binding: 0,
                visibility: wgpu::ShaderStages::VERTEX_FRAGMENT,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Uniform,
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            }],
        });
        let globals_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("globals"),
            layout: &globals_layout,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: globals.as_entire_binding(),
            }],
        });
        let layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("world"),
            bind_group_layouts: &[Some(&globals_layout)],
            immediate_size: 0,
        });

        let chunk_buffers = [
            Some(wgpu::VertexBufferLayout {
                array_stride: std::mem::size_of::<Vertex>() as u64,
                step_mode: wgpu::VertexStepMode::Vertex,
                attributes: &wgpu::vertex_attr_array![0 => Uint8x4, 1 => Unorm8x4],
            }),
            Some(wgpu::VertexBufferLayout {
                array_stride: 12,
                step_mode: wgpu::VertexStepMode::Instance,
                attributes: &wgpu::vertex_attr_array![2 => Float32x3],
            }),
        ];
        let depth = |write: bool| wgpu::DepthStencilState {
            format: DEPTH_FORMAT,
            depth_write_enabled: Some(write),
            depth_compare: Some(wgpu::CompareFunction::LessEqual),
            stencil: Default::default(),
            bias: Default::default(),
        };
        let pipeline = |label: &str,
                        vs: &str,
                        fs: &str,
                        buffers: &[Option<wgpu::VertexBufferLayout>],
                        blend: Option<wgpu::BlendState>,
                        depth_write: bool,
                        cull: Option<wgpu::Face>| {
            device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some(label),
                layout: Some(&layout),
                vertex: wgpu::VertexState {
                    module: &shader,
                    entry_point: Some(vs),
                    buffers,
                    compilation_options: Default::default(),
                },
                primitive: wgpu::PrimitiveState {
                    cull_mode: cull,
                    ..Default::default()
                },
                depth_stencil: Some(depth(depth_write)),
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &shader,
                    entry_point: Some(fs),
                    targets: &[Some(wgpu::ColorTargetState {
                        format,
                        blend,
                        write_mask: wgpu::ColorWrites::ALL,
                    })],
                    compilation_options: Default::default(),
                }),
                multiview_mask: None,
                cache: None,
            })
        };
        let opaque_pipeline = pipeline(
            "opaque",
            "vs_chunk",
            "fs_opaque",
            &chunk_buffers,
            None,
            true,
            Some(wgpu::Face::Back),
        );
        let water_pipeline = pipeline(
            "water",
            "vs_chunk",
            "fs_water",
            &chunk_buffers,
            Some(wgpu::BlendState::ALPHA_BLENDING),
            false,
            None,
        );
        let box_buffers = [
            Some(wgpu::VertexBufferLayout {
                array_stride: std::mem::size_of::<BoxVertex>() as u64,
                step_mode: wgpu::VertexStepMode::Vertex,
                attributes: &wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32],
            }),
            Some(wgpu::VertexBufferLayout {
                array_stride: std::mem::size_of::<BoxInstance>() as u64,
                step_mode: wgpu::VertexStepMode::Instance,
                attributes: &wgpu::vertex_attr_array![2 => Float32x3, 3 => Float32x3, 4 => Float32x4],
            }),
        ];
        let box_pipeline = pipeline(
            "boxes",
            "vs_box",
            "fs_opaque",
            &box_buffers,
            None,
            true,
            Some(wgpu::Face::Back),
        );
        let line_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("lines"),
            layout: Some(&layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_line"),
                buffers: &[Some(wgpu::VertexBufferLayout {
                    array_stride: std::mem::size_of::<LineVertex>() as u64,
                    step_mode: wgpu::VertexStepMode::Vertex,
                    attributes: &wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x4],
                })],
                compilation_options: Default::default(),
            },
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::LineList,
                ..Default::default()
            },
            depth_stencil: Some(depth(false)),
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_line"),
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: Some(wgpu::BlendState::ALPHA_BLENDING),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
                compilation_options: Default::default(),
            }),
            multiview_mask: None,
            cache: None,
        });
        let view_globals = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("view globals"),
            size: std::mem::size_of::<Globals>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let view_globals_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("view globals"),
            layout: &globals_layout,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: view_globals.as_entire_binding(),
            }],
        });

        let blit_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("blit"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering),
                    count: None,
                },
            ],
        });
        let blit_pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("blit"),
            bind_group_layouts: &[Some(&blit_layout)],
            immediate_size: 0,
        });
        let blit_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("blit"),
            layout: Some(&blit_pipeline_layout),
            vertex: wgpu::VertexState {
                module: &blit_shader,
                entry_point: Some("vs_blit"),
                buffers: &[],
                compilation_options: Default::default(),
            },
            primitive: Default::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module: &blit_shader,
                entry_point: Some("fs_blit"),
                targets: &[Some(format.into())],
                compilation_options: Default::default(),
            }),
            multiview_mask: None,
            cache: None,
        });
        let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("scene"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });
        let cube = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("cube"),
            contents: bytemuck::cast_slice(&cube_vertices()),
            usage: wgpu::BufferUsages::VERTEX,
        });
        let egui = egui_wgpu::Renderer::new(&device, format, Default::default());

        Ok(Self {
            present_modes: caps.present_modes,
            device,
            queue,
            surface,
            config,
            egui,
            scaler: ScaleController::default(),
            backend,
            globals,
            globals_group,
            opaque_pipeline,
            water_pipeline,
            box_pipeline,
            line_pipeline,
            view_globals,
            view_globals_group,
            blit_pipeline,
            blit_layout,
            sampler,
            cube,
            chunks: BTreeMap::new(),
            target: None,
        })
    }

    pub fn resize(&mut self, width: u32, height: u32) {
        self.config.width = width.max(1);
        self.config.height = height.max(1);
        self.surface.configure(&self.device, &self.config);
    }

    /// Vsync on: present at the display rate. Off: as fast as possible.
    pub fn set_vsync(&mut self, vsync: bool) {
        let mode = if vsync {
            wgpu::PresentMode::Fifo
        } else if self.present_modes.contains(&wgpu::PresentMode::Immediate) {
            wgpu::PresentMode::Immediate
        } else if self.present_modes.contains(&wgpu::PresentMode::Mailbox) {
            wgpu::PresentMode::Mailbox
        } else {
            wgpu::PresentMode::Fifo
        };
        if self.config.present_mode != mode {
            self.config.present_mode = mode;
            self.surface.configure(&self.device, &self.config);
        }
    }

    pub fn chunk_count(&self) -> usize {
        self.chunks.len()
    }

    pub fn clear_chunks(&mut self) {
        self.chunks.clear();
    }

    pub fn upload_chunk(&mut self, pos: ChunkPos, mesh: &ChunkMesh) {
        if mesh.is_empty() {
            self.chunks.remove(&pos);
            return;
        }
        let min = pos.min_block().min_corner();
        let make = |verts: &[Vertex], idx: &[u32], label: &str| {
            (!idx.is_empty()).then(|| {
                let vb = self
                    .device
                    .create_buffer_init(&wgpu::util::BufferInitDescriptor {
                        label: Some(label),
                        contents: bytemuck::cast_slice(verts),
                        usage: wgpu::BufferUsages::VERTEX,
                    });
                let ib = self
                    .device
                    .create_buffer_init(&wgpu::util::BufferInitDescriptor {
                        label: Some(label),
                        contents: bytemuck::cast_slice(idx),
                        usage: wgpu::BufferUsages::INDEX,
                    });
                (vb, ib, idx.len() as u32)
            })
        };
        let chunk = GpuChunk {
            origin: self
                .device
                .create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("chunk origin"),
                    contents: bytemuck::cast_slice(&min),
                    usage: wgpu::BufferUsages::VERTEX,
                }),
            opaque: make(&mesh.opaque, &mesh.opaque_indices, "chunk opaque"),
            water: make(&mesh.water, &mesh.water_indices, "chunk water"),
        };
        self.chunks.insert(pos, chunk);
    }

    fn ensure_target(&mut self, width: u32, height: u32) {
        if self
            .target
            .as_ref()
            .is_some_and(|t| t.size == (width, height))
        {
            return;
        }
        let tex = |label, format, usage| {
            self.device.create_texture(&wgpu::TextureDescriptor {
                label: Some(label),
                size: wgpu::Extent3d {
                    width,
                    height,
                    depth_or_array_layers: 1,
                },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage,
                view_formats: &[],
            })
        };
        let colour = tex(
            "scene colour",
            self.config.format,
            wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
        );
        let depth = tex(
            "scene depth",
            DEPTH_FORMAT,
            wgpu::TextureUsages::RENDER_ATTACHMENT,
        );
        let view = colour.create_view(&Default::default());
        let blit_group = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("blit"),
            layout: &self.blit_layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(&view),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: wgpu::BindingResource::Sampler(&self.sampler),
                },
            ],
        });
        self.target = Some(Target {
            colour,
            depth,
            blit_group,
            size: (width, height),
        });
    }

    /// Render one frame: the world (if any) at the current scale, then the UI at full size.
    pub fn render(
        &mut self,
        frame: Option<&Frame>,
        egui_jobs: &[egui::ClippedPrimitive],
        egui_delta: &egui::TexturesDelta,
        pixels_per_point: f32,
    ) {
        let surface_tex = match self.surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(t)
            | wgpu::CurrentSurfaceTexture::Suboptimal(t) => t,
            _ => {
                self.surface.configure(&self.device, &self.config);
                return;
            }
        };
        let surface_view = surface_tex.texture.create_view(&Default::default());
        let mut encoder = self.device.create_command_encoder(&Default::default());

        if let Some(frame) = frame {
            let w = ((self.config.width as f32 * self.scaler.scale) as u32).max(1);
            let h = ((self.config.height as f32 * self.scaler.scale) as u32).max(1);
            self.ensure_target(w, h);
            self.draw_world(&mut encoder, frame, w, h);
            let target = self.target.as_ref().expect("created above");
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("blit"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &surface_view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                ..Default::default()
            });
            pass.set_pipeline(&self.blit_pipeline);
            pass.set_bind_group(0, &target.blit_group, &[]);
            pass.draw(0..3, 0..1);
        }

        // UI on top.
        let screen = egui_wgpu::ScreenDescriptor {
            size_in_pixels: [self.config.width, self.config.height],
            pixels_per_point,
        };
        for (id, deltas) in &egui_delta.set {
            for delta in deltas.iter() {
                self.egui
                    .update_texture(&self.device, &self.queue, *id, delta);
            }
        }
        let extra =
            self.egui
                .update_buffers(&self.device, &self.queue, &mut encoder, egui_jobs, &screen);
        {
            let pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("ui"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &surface_view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: if frame.is_some() {
                            wgpu::LoadOp::Load
                        } else {
                            wgpu::LoadOp::Clear(wgpu::Color {
                                r: 0.08,
                                g: 0.1,
                                b: 0.13,
                                a: 1.0,
                            })
                        },
                        store: wgpu::StoreOp::Store,
                    },
                })],
                ..Default::default()
            });
            let mut pass = pass.forget_lifetime();
            self.egui.render(&mut pass, egui_jobs, &screen);
        }
        for id in &egui_delta.free {
            self.egui.free_texture(id);
        }
        self.queue
            .submit(extra.into_iter().chain(std::iter::once(encoder.finish())));
        self.queue.present(surface_tex);
    }

    fn draw_world(&mut self, encoder: &mut wgpu::CommandEncoder, frame: &Frame, w: u32, h: u32) {
        let (sy, cy) = frame.yaw.sin_cos();
        let (sp, cp) = frame.pitch.sin_cos();
        let forward = Vec3::new(cy * cp, sy * cp, sp);
        let view = glam::camera::rh::view::look_to_mat4(frame.eye, forward, Vec3::Z);
        let proj = glam::camera::rh::proj::directx::perspective(
            frame.fov_degrees.to_radians(),
            w as f32 / h as f32,
            0.05,
            VIEW_DISTANCE * 1.5,
        );
        let fog = [
            ((frame.fog_rgb >> 16) & 0xFF) as f32 / 255.0,
            ((frame.fog_rgb >> 8) & 0xFF) as f32 / 255.0,
            (frame.fog_rgb & 0xFF) as f32 / 255.0,
        ];
        let (fog_rgb, fog_distance) = if frame.underwater {
            ([0.12, 0.28, 0.42], UNDERWATER_FOG)
        } else {
            (fog, VIEW_DISTANCE)
        };
        let globals = Globals {
            view_proj: (proj * view).to_cols_array_2d(),
            camera: [frame.eye.x, frame.eye.y, frame.eye.z, 0.0],
            fog: [fog_rgb[0], fog_rgb[1], fog_rgb[2], fog_distance],
            params: [
                VIEW_DISTANCE,
                frame.underwater as u32 as f32,
                WATER_ALPHA,
                0.0,
            ],
        };
        self.queue
            .write_buffer(&self.globals, 0, bytemuck::bytes_of(&globals));
        let view_space = Globals {
            view_proj: (proj * glam::camera::rh::view::look_to_mat4(Vec3::ZERO, Vec3::X, Vec3::Z))
                .to_cols_array_2d(),
            camera: [0.0; 4],
            fog: [fog_rgb[0], fog_rgb[1], fog_rgb[2], 1.0e6],
            params: [1.0e6, 0.0, WATER_ALPHA, 0.0],
        };
        self.queue
            .write_buffer(&self.view_globals, 0, bytemuck::bytes_of(&view_space));
        let lines = (!frame.lines.is_empty()).then(|| {
            self.device
                .create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("lines"),
                    contents: bytemuck::cast_slice(&frame.lines),
                    usage: wgpu::BufferUsages::VERTEX,
                })
        });
        let view_boxes = (!frame.view_boxes.is_empty()).then(|| {
            self.device
                .create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("view boxes"),
                    contents: bytemuck::cast_slice(&frame.view_boxes),
                    usage: wgpu::BufferUsages::VERTEX,
                })
        });

        let boxes = (!frame.boxes.is_empty()).then(|| {
            self.device
                .create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("boxes"),
                    contents: bytemuck::cast_slice(&frame.boxes),
                    usage: wgpu::BufferUsages::VERTEX,
                })
        });

        let target = self.target.as_ref().expect("ensured");
        let colour_view = target.colour.create_view(&Default::default());
        let depth_view = target.depth.create_view(&Default::default());
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("world"),
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: &colour_view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color {
                        r: fog_rgb[0] as f64,
                        g: fog_rgb[1] as f64,
                        b: fog_rgb[2] as f64,
                        a: 1.0,
                    }),
                    store: wgpu::StoreOp::Store,
                },
            })],
            depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                view: &depth_view,
                depth_ops: Some(wgpu::Operations {
                    load: wgpu::LoadOp::Clear(1.0),
                    store: wgpu::StoreOp::Store,
                }),
                stencil_ops: None,
            }),
            ..Default::default()
        });
        pass.set_bind_group(0, &self.globals_group, &[]);

        let reach = VIEW_DISTANCE + CHUNK_SIZE as f32 * BLOCK_SIZE;
        let visible: Vec<&GpuChunk> = self
            .chunks
            .iter()
            .filter(|(pos, _)| {
                let c = pos.center();
                let (dx, dy) = (c[0] - frame.eye.x, c[1] - frame.eye.y);
                dx * dx + dy * dy <= reach * reach
            })
            .map(|(_, c)| c)
            .collect();

        pass.set_pipeline(&self.opaque_pipeline);
        for chunk in &visible {
            if let Some((vb, ib, n)) = &chunk.opaque {
                pass.set_vertex_buffer(0, vb.slice(..));
                pass.set_vertex_buffer(1, chunk.origin.slice(..));
                pass.set_index_buffer(ib.slice(..), wgpu::IndexFormat::Uint32);
                pass.draw_indexed(0..*n, 0, 0..1);
            }
        }
        if let Some(boxes) = &boxes {
            pass.set_pipeline(&self.box_pipeline);
            pass.set_vertex_buffer(0, self.cube.slice(..));
            pass.set_vertex_buffer(1, boxes.slice(..));
            pass.draw(0..36, 0..frame.boxes.len() as u32);
        }
        pass.set_pipeline(&self.water_pipeline);
        for chunk in &visible {
            if let Some((vb, ib, n)) = &chunk.water {
                pass.set_vertex_buffer(0, vb.slice(..));
                pass.set_vertex_buffer(1, chunk.origin.slice(..));
                pass.set_index_buffer(ib.slice(..), wgpu::IndexFormat::Uint32);
                pass.draw_indexed(0..*n, 0, 0..1);
            }
        }
        if let Some(lines) = &lines {
            pass.set_pipeline(&self.line_pipeline);
            pass.set_vertex_buffer(0, lines.slice(..));
            pass.draw(0..frame.lines.len() as u32, 0..1);
        }
        drop(pass);

        // The held tool: camera space, fresh depth so it is never inside walls.
        if let Some(view_boxes) = &view_boxes {
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("held tool"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &colour_view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Load,
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                    view: &depth_view,
                    depth_ops: Some(wgpu::Operations {
                        load: wgpu::LoadOp::Clear(1.0),
                        store: wgpu::StoreOp::Store,
                    }),
                    stencil_ops: None,
                }),
                ..Default::default()
            });
            pass.set_bind_group(0, &self.view_globals_group, &[]);
            pass.set_pipeline(&self.box_pipeline);
            pass.set_vertex_buffer(0, self.cube.slice(..));
            pass.set_vertex_buffer(1, view_boxes.slice(..));
            pass.draw(0..36, 0..frame.view_boxes.len() as u32);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scale_drops_when_slow_and_recovers() {
        let mut s = ScaleController::default();
        for _ in 0..200 {
            s.update(1.0 / 30.0, 1.0 / 60.0, true);
        }
        assert_eq!(s.scale, MIN_SCALE);
        for _ in 0..2000 {
            s.update(1.0 / 144.0, 1.0 / 60.0, true);
        }
        assert_eq!(s.scale, 1.0);
        s.update(1.0, 1.0 / 60.0, false);
        assert_eq!(s.scale, 1.0);
    }

    #[test]
    fn cube_has_36_vertices_standing_on_zero() {
        let v = cube_vertices();
        assert_eq!(v.len(), 36);
        assert!(v.iter().all(|p| (0.0..=1.0).contains(&p.corner[2])));
    }
}
