use super::{InitialState, Model};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use wgpu::*;

const WORKGROUP: u32 = 16;
const TEXEL_BYTES: u32 = 8;
const FORMAT: TextureFormat = TextureFormat::Rg32Float;
const RECORD_BYTES: u32 = 32;

/// Reusable Euler pipeline for a single device and its queue. Simulations
/// retain cheap handles to the solver resources they use.
///
/// Serialize pipeline creation, submission and polling on the device. The
/// device owner must monitor device loss and uncaptured errors (including
/// allocation and submission failures) and discard affected work on error.
/// Construction also checks scoped GPU errors before returning resources.
#[derive(Clone)]
pub struct GpuSolver {
    device: Device,
    queue: Queue,
    layout: BindGroupLayout,
    euler: ComputePipeline,
    stride: u32,
}

/// Coefficients as used in shader arithmetic. Promote these directly for replay.
#[derive(Clone, Copy, Debug)]
pub struct GpuCoefficients {
    pub diffusion: [f32; 2],
    pub f: f32,
    pub loss: f32,
}

impl GpuCoefficients {
    fn new(model: Model) -> Result<Self, &'static str> {
        let [a, b] = model.diffusion.coefficients()?;
        let loss = model.rates.loss()?;
        let narrow = |v: f64| {
            let value = v as f32;
            if v != 0.0 && !value.is_normal() {
                return Err("coefficient overflows or underflows FP32");
            }
            Ok(value)
        };
        Ok(Self {
            diffusion: [narrow(a)?, narrow(b)?],
            f: narrow(model.rates.f)?,
            loss: narrow(loss)?,
        })
    }
}

/// A caller-selected sequence of steps. Both timesteps must be positive
/// normal FP32 values after rounding, with the final step strictly shorter.
#[derive(Clone, Copy, Debug)]
pub struct StepBatch {
    pub full_steps: u32,
    pub dt: f64,
    pub final_dt: Option<f64>,
}

impl StepBatch {
    fn timesteps(self) -> Result<(f32, Option<f32>), &'static str> {
        if self.full_steps == 0 && self.final_dt.is_none() {
            return Err("empty integration batch");
        }
        let narrow = |dt: f64| {
            let value = dt as f32;
            if !value.is_normal() || value <= 0.0 {
                return Err("timestep must round to a positive normal FP32 value");
            }
            Ok(value)
        };
        let dt = narrow(self.dt)?;
        let last = self.final_dt.map(narrow).transpose()?;
        if last.is_some_and(|v| v >= dt) {
            return Err("final timestep must be shorter than the full timestep in FP32");
        }
        Ok((dt, last))
    }
}

/// One independent notification per batch. Keep it with the caller's
/// trajectory accounting, even when replacing a simulation's state.
pub struct Submission {
    batch: StepBatch,
    done: Arc<AtomicBool>,
}

impl Submission {
    /// Exact promotions of the submitted FP32 timesteps.
    pub fn effective_batch(&self) -> StepBatch {
        self.batch
    }

    /// Whether the queue callback fired. This does not validate execution or
    /// the field. Browser wgpu can also fire it on a rejected promise.
    /// Drive callbacks with device.poll(PollType::Poll) on native or return
    /// to the browser event loop on WebGPU.
    pub fn is_complete(&self) -> bool {
        self.done.load(Ordering::Relaxed)
    }
}

// Pop all scopes synchronously before yielding to unrelated device users.
fn creation_scopes(device: &Device) -> [ErrorScopeGuard; 3] {
    [
        ErrorFilter::Internal,
        ErrorFilter::OutOfMemory,
        ErrorFilter::Validation,
    ]
    .map(|filter| device.push_error_scope(filter))
}

async fn check_creation(
    [internal, memory, validation]: [ErrorScopeGuard; 3],
) -> Result<(), String> {
    let validation = validation.pop();
    let memory = memory.pop();
    let internal = internal.pop();
    for error in [memory, internal, validation] {
        if let Some(error) = error.await {
            return Err(error.to_string());
        }
    }
    Ok(())
}

impl GpuSolver {
    pub async fn new(device: &Device, queue: &Queue) -> Result<Self, String> {
        let limits = device.limits();
        if limits.max_compute_workgroup_size_x < WORKGROUP
            || limits.max_compute_workgroup_size_y < WORKGROUP
            || limits.max_compute_workgroup_size_z < 1
            || limits.max_compute_invocations_per_workgroup < WORKGROUP * WORKGROUP
        {
            return Err("device does not support 16 × 16 compute workgroups".into());
        }
        // RG32Float sampling (unfilterable), storage writes and both copy
        // directions are core WebGPU capabilities. No optional features.
        let record = u64::from(RECORD_BYTES);
        let alignment = limits.min_uniform_buffer_offset_alignment;
        if !alignment.is_power_of_two() {
            return Err("unsupported uniform buffer alignment".into());
        }
        let stride = RECORD_BYTES.next_multiple_of(alignment);
        if limits.max_bind_groups < 1
            || limits.max_bindings_per_bind_group < 3
            || limits.max_sampled_textures_per_shader_stage < 1
            || limits.max_storage_textures_per_shader_stage < 1
            || limits.max_uniform_buffers_per_shader_stage < 1
            || limits.max_buffers_and_acceleration_structures_per_shader_stage < 1
            || limits.max_dynamic_uniform_buffers_per_pipeline_layout < 1
            || limits.max_uniform_buffer_binding_size < record
            || limits.max_buffer_size < u64::from(stride) + record
        {
            return Err("device limits do not support Euler resource bindings".into());
        }
        let scopes = creation_scopes(device);
        let entry = |binding, ty| BindGroupLayoutEntry {
            binding,
            visibility: ShaderStages::COMPUTE,
            ty,
            count: None,
        };
        let layout = device.create_bind_group_layout(&BindGroupLayoutDescriptor {
            label: Some("Euler"),
            entries: &[
                entry(
                    0,
                    BindingType::Texture {
                        sample_type: TextureSampleType::Float { filterable: false },
                        view_dimension: TextureViewDimension::D2,
                        multisampled: false,
                    },
                ),
                entry(
                    1,
                    BindingType::StorageTexture {
                        access: StorageTextureAccess::WriteOnly,
                        format: FORMAT,
                        view_dimension: TextureViewDimension::D2,
                    },
                ),
                entry(
                    2,
                    BindingType::Buffer {
                        ty: BufferBindingType::Uniform,
                        has_dynamic_offset: true,
                        min_binding_size: BufferSize::new(record),
                    },
                ),
            ],
        });
        let pipeline_layout = device.create_pipeline_layout(&PipelineLayoutDescriptor {
            label: Some("Euler"),
            bind_group_layouts: &[Some(&layout)],
            immediate_size: 0,
        });
        let module = device.create_shader_module(ShaderModuleDescriptor {
            label: Some("Gray–Scott"),
            source: ShaderSource::Wgsl(include_str!("euler.wgsl").into()),
        });
        let euler = device.create_compute_pipeline(&ComputePipelineDescriptor {
            label: Some("Euler"),
            layout: Some(&pipeline_layout),
            module: &module,
            entry_point: Some("euler"),
            compilation_options: Default::default(),
            cache: None,
        });
        check_creation(scopes).await?;
        Ok(Self {
            device: device.clone(),
            queue: queue.clone(),
            layout,
            euler,
            stride,
        })
    }

    /// Allocate two endpoints and submit the complete initial field.
    pub async fn create_sim(
        &self,
        model: Model,
        initial: InitialState<'_>,
    ) -> Result<GpuSim, String> {
        let grid = model.grid;
        grid.cells()?;
        if grid.width.max(grid.height) > 4096 {
            return Err("GPU grid exceeds 4096 cells on an axis".into());
        }
        // This bound also keeps the largest padded copy (128 MiB), byte
        // offsets and dispatch arithmetic in range on 32-bit hosts.
        let size = Extent3d {
            width: grid.width as u32,
            height: grid.height as u32,
            depth_or_array_layers: 1,
        };
        let limits = self.device.limits();
        let side = size.width.max(size.height);
        if side > limits.max_texture_dimension_2d || limits.max_texture_array_layers < 1 {
            return Err("grid exceeds the device texture limits".into());
        }
        if side.div_ceil(WORKGROUP) > limits.max_compute_workgroups_per_dimension {
            return Err("grid exceeds the device dispatch limit".into());
        }
        if readback_bytes(size) > limits.max_buffer_size {
            return Err("padded readback exceeds the device buffer limit".into());
        }
        let coefficients = GpuCoefficients::new(model)?;
        let bytes = encode_state(model, initial)?;
        let scopes = creation_scopes(&self.device);
        let endpoints = [0, 1].map(|_| {
            self.device.create_texture(&TextureDescriptor {
                label: Some("Gray–Scott endpoint"),
                size,
                mip_level_count: 1,
                sample_count: 1,
                dimension: TextureDimension::D2,
                format: FORMAT,
                usage: TextureUsages::TEXTURE_BINDING
                    | TextureUsages::STORAGE_BINDING
                    | TextureUsages::COPY_SRC
                    | TextureUsages::COPY_DST,
                view_formats: &[],
            })
        });
        let params = self.device.create_buffer(&BufferDescriptor {
            label: Some("Euler parameters"),
            size: u64::from(self.stride) + u64::from(RECORD_BYTES),
            usage: BufferUsages::UNIFORM | BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        // The reusable groups retain the views for both directions.
        let views = endpoints
            .each_ref()
            .map(|t| t.create_view(&Default::default()));
        let groups = [0, 1].map(|i| {
            self.device.create_bind_group(&BindGroupDescriptor {
                label: Some("Euler"),
                layout: &self.layout,
                entries: &[
                    BindGroupEntry {
                        binding: 0,
                        resource: BindingResource::TextureView(&views[i]),
                    },
                    BindGroupEntry {
                        binding: 1,
                        resource: BindingResource::TextureView(&views[1 - i]),
                    },
                    BindGroupEntry {
                        binding: 2,
                        resource: BindingResource::Buffer(BufferBinding {
                            buffer: &params,
                            offset: 0,
                            size: BufferSize::new(u64::from(RECORD_BYTES)),
                        }),
                    },
                ],
            })
        });
        let mut sim = GpuSim {
            solver: self.clone(),
            model,
            coefficients,
            endpoints,
            params,
            groups,
            current: 0,
        };
        sim.upload(bytes);
        check_creation(scopes).await?;
        Ok(sim)
    }
}

fn encode_state(model: Model, initial: InitialState<'_>) -> Result<Vec<u8>, &'static str> {
    let field = initial.resolve(model)?;
    if field.len() != model.grid.cells()? {
        return Err("expected one concentration pair per cell");
    }
    let mut bytes = Vec::new();
    bytes
        .try_reserve_exact(field.len() * TEXEL_BYTES as usize)
        .map_err(|_| "cannot allocate concentration upload")?;
    for &value in field.iter().flatten() {
        let v = value as f32;
        // Preserve representable subnormal texels for exact transfers. GPU
        // arithmetic may flush them to zero during subsequent integration.
        if !v.is_finite() || (value != 0.0 && v == 0.0) {
            return Err("concentration is nonfinite or outside FP32 range");
        }
        bytes.extend_from_slice(&v.to_le_bytes());
    }
    Ok(bytes)
}

/// One independent trajectory. Only explicit snapshots move results to the CPU.
pub struct GpuSim {
    solver: GpuSolver,
    model: Model,
    coefficients: GpuCoefficients,
    endpoints: [Texture; 2],
    params: Buffer,
    groups: [BindGroup; 2],
    // Latest submitted endpoint. Completion belongs to each Submission.
    current: usize,
}

impl GpuSim {
    pub fn model(&self) -> Model {
        self.model
    }

    pub fn coefficients(&self) -> GpuCoefficients {
        self.coefficients
    }

    /// Validate before enqueuing a fresh trajectory. Prior submissions and
    /// snapshots retain their own notifications and results.
    pub fn replace(&mut self, initial: InitialState<'_>) -> Result<(), &'static str> {
        let bytes = encode_state(self.model, initial)?;
        self.upload(bytes);
        Ok(())
    }

    fn upload(&mut self, bytes: Vec<u8>) {
        // Always restart at endpoint zero. The next dispatch overwrites
        // every cell of endpoint one before it can be sampled.
        let first = &self.endpoints[0];
        let queue = &self.solver.queue;
        queue.write_texture(
            first.as_image_copy(),
            &bytes,
            TexelCopyBufferLayout {
                offset: 0,
                bytes_per_row: Some(first.width() * TEXEL_BYTES),
                rows_per_image: None,
            },
            first.size(),
        );
        queue.submit([]);
        self.current = 0;
    }

    /// Submit one compute pass without waiting for earlier work or reading
    /// back results. The caller chooses batch size and outstanding depth.
    pub fn submit(&mut self, batch: StepBatch) -> Result<Submission, &'static str> {
        let (dt, last) = batch.timesteps()?;
        let solver = &self.solver;
        let size = self.endpoints[0].size();
        let mut encoder = solver.device.create_command_encoder(&Default::default());
        let mut current = self.current;
        {
            let mut pass = encoder.begin_compute_pass(&Default::default());
            pass.set_pipeline(&solver.euler);
            let full = std::iter::repeat_n(0, batch.full_steps as usize);
            for offset in full.chain(last.map(|_| solver.stride)) {
                pass.set_bind_group(0, &self.groups[current], &[offset]);
                pass.dispatch_workgroups(
                    size.width.div_ceil(WORKGROUP),
                    size.height.div_ceil(WORKGROUP),
                    1,
                );
                current = 1 - current;
            }
        }
        // Writes precede this command buffer in queue order. Never overwrite
        // a record between dispatches in the same submission.
        let write = |offset, step| {
            // WGSL Parameters: diffusion at 0, feed at 8, loss at 12,
            // dt at 16 and 12 bytes of trailing padding.
            let c = self.coefficients;
            let [a, b] = c.diffusion;
            let record = [a, b, c.f, c.loss, step, 0.0, 0.0, 0.0].map(f32::to_le_bytes);
            solver
                .queue
                .write_buffer(&self.params, offset, record.as_flattened());
        };
        if batch.full_steps != 0 {
            write(0, dt);
        }
        if let Some(step) = last {
            write(u64::from(solver.stride), step);
        }
        let done = Arc::new(AtomicBool::new(false));
        let flag = done.clone();
        encoder.on_submitted_work_done(move || flag.store(true, Ordering::Relaxed));
        solver.queue.submit([encoder.finish()]);
        self.current = current;
        Ok(Submission {
            batch: StepBatch {
                full_steps: batch.full_steps,
                dt: f64::from(dt),
                final_dt: last.map(f64::from),
            },
            done,
        })
    }

    /// Immediately submit a snapshot of the latest submitted endpoint.
    /// Later work may reuse either texture without waiting for retrieval.
    /// As with [Self::submit], the caller must check for device errors
    /// independently of the callback result.
    pub fn readback(&self) -> Readback {
        let texture = &self.endpoints[self.current];
        let size = texture.size();
        let device = &self.solver.device;
        let buffer = device.create_buffer(&BufferDescriptor {
            label: Some("Gray–Scott snapshot"),
            size: readback_bytes(size),
            usage: BufferUsages::MAP_READ | BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let mut encoder = device.create_command_encoder(&Default::default());
        encoder.copy_texture_to_buffer(
            texture.as_image_copy(),
            TexelCopyBufferInfo {
                buffer: &buffer,
                layout: TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(row_pitch(size)),
                    rows_per_image: None,
                },
            },
            size,
        );
        let (sender, ready) = mpsc::channel();
        encoder.map_buffer_on_submit(&buffer, MapMode::Read, .., move |result| {
            // The caller may have dropped an unwanted snapshot.
            let _ = sender.send(result);
        });
        let _index = self.solver.queue.submit([encoder.finish()]);
        Readback {
            buffer: Some(buffer),
            size,
            ready,
            #[cfg(not(target_arch = "wasm32"))]
            device: device.clone(),
            #[cfg(not(target_arch = "wasm32"))]
            index: _index,
        }
    }
}

fn row_pitch(size: Extent3d) -> u32 {
    (size.width * TEXEL_BYTES).next_multiple_of(COPY_BYTES_PER_ROW_ALIGNMENT)
}

fn readback_bytes(size: Extent3d) -> u64 {
    u64::from(row_pitch(size)) * u64::from(size.height)
}

/// One submitted snapshot. Drive callbacks as for [Submission::is_complete].
pub struct Readback {
    buffer: Option<Buffer>,
    size: Extent3d,
    ready: mpsc::Receiver<Result<(), BufferAsyncError>>,
    #[cfg(not(target_arch = "wasm32"))]
    device: Device,
    #[cfg(not(target_arch = "wasm32"))]
    index: SubmissionIndex,
}

impl Readback {
    /// Take the mapped field once, in row-major `[A, B]` order, x fastest.
    /// Returns None while pending. Nonfinite results are preserved.
    pub fn try_read(&mut self) -> Result<Option<Vec<[f32; 2]>>, String> {
        let mapped = match self.ready.try_recv() {
            Ok(result) => result,
            Err(mpsc::TryRecvError::Empty) => return Ok(None),
            Err(mpsc::TryRecvError::Disconnected) => {
                return Err("snapshot already taken or mapping callback dropped".into());
            }
        };
        let buffer = self
            .buffer
            .take()
            .expect("one mapping callback per snapshot");
        mapped.map_err(|error| error.to_string())?;
        let result = self.decode(&buffer);
        buffer.unmap();
        result.map(Some)
    }

    fn decode(&self, buffer: &Buffer) -> Result<Vec<[f32; 2]>, String> {
        let width = self.size.width as usize;
        let mut cells = Vec::new();
        cells
            .try_reserve_exact(width * self.size.height as usize)
            .map_err(|_| "cannot allocate snapshot field")?;
        let data = buffer
            .get_mapped_range(..)
            .map_err(|error| error.to_string())?;
        for row in data.chunks_exact(row_pitch(self.size) as usize) {
            let (words, _) = row[..width * TEXEL_BYTES as usize].as_chunks::<4>();
            for &[a, b] in words.as_chunks::<2>().0 {
                cells.push([f32::from_le_bytes(a), f32::from_le_bytes(b)]);
            }
        }
        Ok(cells)
    }

    /// Wait only through this copy, with a bounded native device poll.
    #[cfg(not(target_arch = "wasm32"))]
    pub fn wait(&mut self, timeout: std::time::Duration) -> Result<Vec<[f32; 2]>, String> {
        self.device
            .poll(PollType::Wait {
                submission_index: Some(self.index.clone()),
                timeout: Some(timeout),
            })
            .map_err(|error| error.to_string())?;
        self.try_read()?
            .ok_or_else(|| "snapshot mapping still pending after device poll".into())
    }
}
