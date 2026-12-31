use super::{Camera, Coordinates, Sampling, StyleUniform, Uniform, stroke};
use crate::rds::{
    Endpoint, GpuSolver, Observation, Player, Trajectory, Visualization,
    gpu::{check_creation, creation_scopes},
    palettes,
};
use std::sync::{Arc, OnceLock};
use wgpu::*;

const SHADER: &str = concat!(
    include_str!("../field.wgsl"),
    include_str!("../style.wgsl"),
    include_str!("../contours.wgsl"),
    include_str!("output.wgsl"),
);
const PATTERN: &[u8; 256 * 8] = include_bytes!("../coverage.f32le");
const FIELD_BYTES: u64 = size_of::<Uniform>() as u64;
const STYLE_BYTES: u64 = size_of::<StyleUniform>() as u64;

/// A caller-owned resolved image. Submit all dependent reads on the same
/// queue (or abandon them) before rendering into this allocation again.
/// Cloned views keep the allocation alive but see subsequent overwrites.
pub struct Output {
    queue: Arc<Queue>,
    view: TextureView,
    binding: BindGroup,
}

impl Output {
    /// For sampling the display image or copying via TextureView::texture.
    /// Treat both as read-only and leave destruction to the last handle.
    pub fn view(&self) -> &TextureView {
        &self.view
    }
}

struct Writer {
    layout: BindGroupLayout,
    pipeline: ComputePipeline,
}

/// Use endpoints and images from this solver or its clones, even when
/// multiple solvers share a device. Serialize creation, submission
/// and polling as for [GpuSolver]. Use the same error cell as [Trajectory].
/// Discard affected results on any device error, including errors reported
/// after submission. A submission index does not imply completion or success.
pub struct Renderer {
    /// Optional rows per submission, a positive multiple of eight. All strips
    /// are enqueued immediately. This does not bound outstanding work.
    pub strip_rows: Option<u32>,
    device: Device,
    queue: Arc<Queue>,
    error: Arc<OnceLock<String>>,
    limits: Limits,
    display: Writer,
    linear: Writer,
    inputs: BindGroupLayout,
    field: Buffer,
    style: Buffer,
    stops: Buffer,
    pattern: Buffer,
    axes: Buffer,
    coordinates: Option<Coordinates>,
    // Only the last two source allocations, for alternating solver buffers.
    bindings: [Option<(Buffer, BindGroup)>; 2],
}

impl Renderer {
    pub async fn new(solver: &GpuSolver, error: Arc<OnceLock<String>>) -> Result<Self, String> {
        let (device, queue) = solver.handles();
        if let Some(message) = error.get() {
            return Err(message.clone());
        }
        let limits = device.limits();
        let catalog = palettes::linear_stops();
        let palette_bytes = catalog.len() as u64;
        // A solver already requires at least 32 × 8 invocations per group.
        // Core WebGPU guarantees write-only storage for both formats.
        if limits.max_bind_groups < 2
            || limits.max_bind_groups_plus_vertex_buffers < 2
            || limits.max_bindings_per_bind_group < 6
            || limits.max_storage_buffers_per_shader_stage < 4
            || limits.max_uniform_buffers_per_shader_stage < 2
            || limits.max_buffers_and_acceleration_structures_per_shader_stage < 6
            || limits.max_storage_textures_per_shader_stage < 1
            || limits.max_uniform_buffer_binding_size < STYLE_BYTES
            || limits.max_storage_buffer_binding_size < palette_bytes
            || limits.max_buffer_size < palette_bytes
        {
            return Err("device limits do not support scientific rendering bindings".into());
        }

        // Allocate both axes once, even for resizes. At most four sites per
        // pixel and two margins at the maximum fitted side and stroke width.
        // Cap at the binding limit and check the actual request in coordinates.
        let side = limits.max_texture_dimension_2d;
        let n = Sampling::Four as u32;
        let (_, margin) = super::support(super::MAX_THICKNESS, f64::from(side), n)?;
        let capacity = (u64::from(n) * u64::from(side) + 2 * u64::from(margin)) * 2 * 8;
        let capacity = capacity
            .min(limits.max_buffer_size)
            .min(limits.max_storage_buffer_binding_size)
            / 8
            * 8;
        let scopes = creation_scopes(device);
        let storage = BufferBindingType::Storage { read_only: true };
        let entry = |binding, ty, size| BindGroupLayoutEntry {
            binding,
            visibility: ShaderStages::COMPUTE,
            ty: BindingType::Buffer {
                ty,
                has_dynamic_offset: false,
                min_binding_size: BufferSize::new(size),
            },
            count: None,
        };
        let inputs = device.create_bind_group_layout(&BindGroupLayoutDescriptor {
            label: Some("Scientific inputs"),
            entries: &[
                entry(0, storage, 8),
                entry(1, storage, 8),
                entry(2, BufferBindingType::Uniform, FIELD_BYTES),
                entry(3, BufferBindingType::Uniform, STYLE_BYTES),
                entry(4, storage, palette_bytes),
                entry(5, storage, PATTERN.len() as u64),
            ],
        });
        let module = device.create_shader_module(ShaderModuleDescriptor {
            label: Some("Scientific rendering"),
            source: ShaderSource::Wgsl(SHADER.into()),
        });
        let writer = |name, binding, format| {
            let layout = device.create_bind_group_layout(&BindGroupLayoutDescriptor {
                label: Some(name),
                entries: &[BindGroupLayoutEntry {
                    binding,
                    visibility: ShaderStages::COMPUTE,
                    ty: BindingType::StorageTexture {
                        access: StorageTextureAccess::WriteOnly,
                        format,
                        view_dimension: TextureViewDimension::D2,
                    },
                    count: None,
                }],
            });
            let pipeline_layout = device.create_pipeline_layout(&PipelineLayoutDescriptor {
                label: Some(name),
                bind_group_layouts: &[Some(&inputs), Some(&layout)],
                immediate_size: 0,
            });
            let pipeline = device.create_compute_pipeline(&ComputePipelineDescriptor {
                label: Some(name),
                layout: Some(&pipeline_layout),
                module: &module,
                entry_point: Some(name),
                compilation_options: Default::default(),
                cache: None,
            });
            Writer { layout, pipeline }
        };
        let display = writer("write_display", 0, TextureFormat::Rgba8Unorm);
        let linear = writer("write_linear", 1, TextureFormat::Rgba32Float);
        let buffer = |name, size, usage| {
            device.create_buffer(&BufferDescriptor {
                label: Some(name),
                size,
                usage: usage | BufferUsages::COPY_DST,
                mapped_at_creation: false,
            })
        };
        let field = buffer("Field", FIELD_BYTES, BufferUsages::UNIFORM);
        let style = buffer("Style", STYLE_BYTES, BufferUsages::UNIFORM);
        let stops = buffer("Linear palettes", palette_bytes, BufferUsages::STORAGE);
        let pattern = buffer("Coverage", PATTERN.len() as u64, BufferUsages::STORAGE);
        let axes = buffer("Sample positions", capacity, BufferUsages::STORAGE);
        check_creation(scopes).await.inspect_err(|e| {
            error.get_or_init(|| e.clone());
        })?;
        if let Some(message) = error.get() {
            return Err(message.clone());
        }
        // These writes precede the first dispatch, even if another device
        // user submits first. Neither buffer changes thereafter.
        queue.write_buffer(&stops, 0, &catalog);
        queue.write_buffer(&pattern, 0, PATTERN);
        Ok(Self {
            strip_rows: None,
            device: device.clone(),
            queue: queue.clone(),
            error,
            limits,
            display,
            linear,
            inputs,
            field,
            style,
            stops,
            pattern,
            axes,
            coordinates: None,
            bindings: [None, None],
        })
    }

    /// Allocate a new image, including for resize. Skip zero-sized surfaces.
    /// Use Rgba8Unorm for explicitly sRGB-encoded display (normally 1×1)
    /// and Rgba32Float for linear offline copies (normally 4×4).
    pub async fn output(
        &self,
        [width, height]: [u32; 2],
        format: TextureFormat,
    ) -> Result<Output, String> {
        self.check()?;
        let side = width.max(height);
        if width.min(height) == 0 || side > self.limits.max_texture_dimension_2d {
            return Err("unsupported physical output size".into());
        }
        if side.div_ceil(8) > self.limits.max_compute_workgroups_per_dimension {
            return Err("output exceeds device dispatch limit".into());
        }
        let mut usage = TextureUsages::STORAGE_BINDING | TextureUsages::COPY_SRC;
        let (layout, binding) = match format {
            TextureFormat::Rgba8Unorm => {
                usage |= TextureUsages::TEXTURE_BINDING;
                (&self.display.layout, 0)
            }
            TextureFormat::Rgba32Float => (&self.linear.layout, 1),
            _ => return Err("expected Rgba8Unorm or Rgba32Float output".into()),
        };
        let scopes = creation_scopes(&self.device);
        let texture = self.device.create_texture(&TextureDescriptor {
            label: Some("Resolved image"),
            size: Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: TextureDimension::D2,
            format,
            usage,
            view_formats: &[],
        });
        let view = texture.create_view(&Default::default());
        let binding = self.device.create_bind_group(&BindGroupDescriptor {
            label: Some("Resolved image"),
            layout,
            entries: &[BindGroupEntry {
                binding,
                resource: BindingResource::TextureView(&view),
            }],
        });
        check_creation(scopes).await.inspect_err(|e| {
            self.error.get_or_init(|| e.clone());
        })?;
        self.check()?;
        Ok(Output {
            queue: self.queue.clone(),
            view,
            binding,
        })
    }

    fn check(&self) -> Result<(), &'static str> {
        if self.error.get().is_some() {
            return Err("GPU device failed, discard renderer and dependent results");
        }
        Ok(())
    }

    /// Reserve and submit the latest interactive endpoint, cancelling the
    /// reservation on rejection. An existing caller's selection stays theirs.
    pub fn draw(
        &mut self,
        player: &mut Player,
        camera: Camera,
        sampling: Sampling,
        view: &Visualization,
        output: &mut Output,
    ) -> Result<SubmissionIndex, &'static str> {
        player.check_draw()?;
        let endpoint = player.select_draw()?;
        let result = self.submit(endpoint, camera, sampling, view, output);
        player.finish_draw();
        result
    }

    /// Submit the current observation and return its requested/effective time tag.
    pub fn observed(
        &mut self,
        trajectory: &Trajectory,
        camera: Camera,
        sampling: Sampling,
        view: &Visualization,
        output: &mut Output,
    ) -> Result<(Observation, SubmissionIndex), &'static str> {
        let (tag, endpoint) = trajectory.observed()?;
        let index = self.submit(endpoint, camera, sampling, view, output)?;
        Ok((tag.clone(), index))
    }

    /// Submit a fresh selection without waiting. For a manual player selection
    /// the caller must still call Player::finish_draw, including on rejection.
    /// Returns the last submission. Device failure can leave a partial image.
    pub fn submit(
        &mut self,
        endpoint: Endpoint<'_>,
        camera: Camera,
        sampling: Sampling,
        view: &Visualization,
        output: &mut Output,
    ) -> Result<SubmissionIndex, &'static str> {
        self.check()?;
        if !Arc::ptr_eq(endpoint.queue, &self.queue) || !Arc::ptr_eq(&output.queue, &self.queue) {
            return Err("endpoint, renderer and output must share a solver");
        }
        let texture = output.view.texture();
        let pixels = [texture.width(), texture.height()];
        let rows = match self.strip_rows {
            None => pixels[1],
            Some(n) if n != 0 && n.is_multiple_of(8) => n,
            Some(_) => return Err("strip rows must be a positive multiple of eight"),
        };
        let cached = self.coordinates.as_ref().filter(|c| {
            c.grid == endpoint.grid
                && c.camera == camera
                && c.pixels == pixels
                && c.n == sampling as u32
                && stroke(&view.style, c.short_side, c.n).is_ok_and(|(_, m)| m == c.margin)
        });
        let (mut field, style) = if let Some(table) = cached {
            table.uniforms(&endpoint, view)?
        } else {
            let bytes = self.coordinates.take().map(|c| c.bytes).unwrap_or_default();
            let table = camera.coordinates(
                endpoint.grid,
                pixels,
                sampling,
                &view.style,
                &self.limits,
                bytes,
            )?;
            let uniforms = table.uniforms(&endpoint, view)?;
            self.queue.write_buffer(&self.axes, 0, &table.bytes);
            self.coordinates = Some(table);
            uniforms
        };

        // Revalidate the selected handle even on a hit. Neither a retained
        // binding nor the solver's parity alone identifies a logical state.
        if let Some(slot) = self
            .bindings
            .iter()
            .position(|slot| slot.as_ref().is_some_and(|(b, _)| b == endpoint.cells))
        {
            self.bindings.swap(0, slot);
        } else {
            fn entry(binding: u32, buffer: &Buffer) -> BindGroupEntry<'_> {
                BindGroupEntry {
                    binding,
                    resource: buffer.as_entire_binding(),
                }
            }
            let group = self.device.create_bind_group(&BindGroupDescriptor {
                label: Some("Scientific inputs"),
                layout: &self.inputs,
                entries: &[
                    entry(0, endpoint.cells),
                    entry(1, &self.axes),
                    entry(2, &self.field),
                    entry(3, &self.style),
                    entry(4, &self.stops),
                    entry(5, &self.pattern),
                ],
            });
            self.bindings.swap(0, 1);
            self.bindings[0] = Some((endpoint.cells.clone(), group));
        }
        let inputs = &self.bindings[0].as_ref().unwrap().1;
        let writer = match texture.format() {
            TextureFormat::Rgba8Unorm => &self.display,
            TextureFormat::Rgba32Float => &self.linear,
            _ => unreachable!("validated output format"),
        };
        self.queue
            .write_buffer(&self.style, 0, style.as_flattened().as_flattened());
        // Write the field record once per submission. The offset is in global pixels,
        // so every strip reads the full tables across both boundaries.
        let mut y = 0;
        loop {
            let height = rows.min(pixels[1] - y);
            field[1][1] = y.to_le_bytes();
            self.queue
                .write_buffer(&self.field, 0, field.as_flattened().as_flattened());
            let mut encoder = self.device.create_command_encoder(&Default::default());
            {
                let mut pass = encoder.begin_compute_pass(&Default::default());
                pass.set_pipeline(&writer.pipeline);
                pass.set_bind_group(0, inputs, &[]);
                pass.set_bind_group(1, &output.binding, &[]);
                pass.dispatch_workgroups(pixels[0].div_ceil(8), height.div_ceil(8), 1);
            }
            let index = self.queue.submit([encoder.finish()]);
            self.check()?;
            y += height;
            if y == pixels[1] {
                return Ok(index);
            }
        }
    }
}
