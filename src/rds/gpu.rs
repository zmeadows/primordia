use super::{Grid, InitialState, Model, Rates};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use wgpu::*;

const TILE: u32 = 26;
const CELL_BYTES: usize = 8;
const RECORD_BYTES: u32 = 32;

/// Reusable integration pipelines for a single device and its queue. Simulations
/// retain cheap handles to the solver resources they use.
///
/// Serialize pipeline creation, submission and polling on the device. The
/// device owner must monitor device loss and uncaptured errors (including
/// allocation and submission failures) and discard affected work on error.
/// Construction also checks scoped GPU errors before returning resources.
#[derive(Clone)]
pub struct GpuSolver {
    device: Device,
    queue: Arc<Queue>,
    layout: BindGroupLayout,
    pipelines: [ComputePipeline; 2],
    uniform_stride: u32,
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

/// A caller-selected sequence of complete integration steps. Both timesteps
/// must be positive normal FP32 values after rounding, with the final step
/// strictly shorter.
#[derive(Clone, Copy, Debug, PartialEq)]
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
pub(super) fn creation_scopes(device: &Device) -> [ErrorScopeGuard; 3] {
    [
        ErrorFilter::Internal,
        ErrorFilter::OutOfMemory,
        ErrorFilter::Validation,
    ]
    .map(|filter| device.push_error_scope(filter))
}

pub(super) async fn check_creation(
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
    pub(super) fn handles(&self) -> (&Device, &Arc<Queue>) {
        (&self.device, &self.queue)
    }

    pub async fn new(device: &Device, queue: &Queue) -> Result<Self, String> {
        let limits = device.limits();
        // Two workgroup planes of 32 × 32 vec2f and four sites per invocation.
        if limits.max_compute_workgroup_size_x < 32
            || limits.max_compute_workgroup_size_y < 8
            || limits.max_compute_workgroup_size_z < 1
            || limits.max_compute_invocations_per_workgroup < 32 * 8
            || limits.max_compute_workgroup_storage_size < 2 * 32 * 32 * CELL_BYTES as u32
        {
            return Err("device does not support 32 × 8 workgroups with 16 KiB of storage".into());
        }
        let record = u64::from(RECORD_BYTES);
        let alignment = limits.min_uniform_buffer_offset_alignment;
        if !alignment.is_power_of_two() {
            return Err("unsupported uniform buffer alignment".into());
        }
        let uniform_stride = RECORD_BYTES.next_multiple_of(alignment);
        if limits.max_bind_groups < 1
            || limits.max_bindings_per_bind_group < 6 // Highest binding is 5.
            || limits.max_storage_buffers_per_shader_stage < 3
            || limits.max_uniform_buffers_per_shader_stage < 1
            || limits.max_buffers_and_acceleration_structures_per_shader_stage < 4
            || limits.max_dynamic_uniform_buffers_per_pipeline_layout < 1
            || limits.max_uniform_buffer_binding_size < record
            || limits.max_buffer_size < u64::from(uniform_stride) + record
        {
            return Err("device limits do not support compensated RK4 bindings".into());
        }

        let scopes = creation_scopes(device);
        let storage = |binding, read_only| BindGroupLayoutEntry {
            binding,
            visibility: ShaderStages::COMPUTE,
            ty: BindingType::Buffer {
                ty: BufferBindingType::Storage { read_only },
                has_dynamic_offset: false,
                min_binding_size: BufferSize::new(CELL_BYTES as u64),
            },
            count: None,
        };
        let uniform = BindGroupLayoutEntry {
            binding: 2,
            visibility: ShaderStages::COMPUTE,
            ty: BindingType::Buffer {
                ty: BufferBindingType::Uniform,
                has_dynamic_offset: true,
                min_binding_size: BufferSize::new(record),
            },
            count: None,
        };
        let layout = device.create_bind_group_layout(&BindGroupLayoutDescriptor {
            label: Some("Gray–Scott fields and parameters"),
            entries: &[
                storage(0, true),
                storage(1, false),
                uniform,
                storage(5, false),
            ],
        });
        let pipeline_layout = device.create_pipeline_layout(&PipelineLayoutDescriptor {
            label: Some("Gray–Scott"),
            bind_group_layouts: &[Some(&layout)],
            immediate_size: 0,
        });
        let module = device.create_shader_module(ShaderModuleDescriptor {
            label: Some("Gray–Scott"),
            source: ShaderSource::Wgsl(include_str!("integrate.wgsl").into()),
        });
        // Swap traversal direction with the endpoints to encourage cache reuse.
        // Correctness is independent of the order in which groups run.
        let pipelines = ["wholeF", "wholeR"].map(|name| {
            device.create_compute_pipeline(&ComputePipelineDescriptor {
                label: Some(name),
                layout: Some(&pipeline_layout),
                module: &module,
                entry_point: Some(name),
                compilation_options: Default::default(),
                cache: None,
            })
        });
        check_creation(scopes).await?;
        Ok(Self {
            device: device.clone(),
            // Native wgpu handle IDs can coincide across independent Instances.
            // Share one identity across the solver, its clones and their resources.
            queue: Arc::new(queue.clone()),
            layout,
            pipelines,
            uniform_stride,
        })
    }

    /// Allocate an independent trajectory and submit the initial state.
    pub async fn create_sim(
        &self,
        model: Model,
        initial: InitialState<'_>,
    ) -> Result<GpuSim, String> {
        let grid = model.grid;
        grid.validate_resolution()?;
        // The resolution policy implies 16..=4096 per axis, as required by
        // wrap() in WGSL. Pitch stays <= 4096, so indices fit u32 and even
        // the largest padded field (128 MiB) fits usize on wasm32.
        let pitch = grid.width.next_multiple_of(4);
        let field_bytes = (pitch * grid.height * CELL_BYTES) as u64;
        let limits = self.device.limits();
        if field_bytes > limits.max_buffer_size
            || field_bytes > limits.max_storage_buffer_binding_size
        {
            return Err("padded field exceeds the device buffer or storage binding limit".into());
        }
        if (grid.width.max(grid.height) as u32).div_ceil(TILE)
            > limits.max_compute_workgroups_per_dimension
        {
            return Err("grid exceeds the device dispatch limit".into());
        }
        let coefficients = GpuCoefficients::new(model)?;
        let bytes = encode_state(model, initial, pitch)?;

        let scopes = creation_scopes(&self.device);
        let buffer = |label, size, usage| {
            self.device.create_buffer(&BufferDescriptor {
                label: Some(label),
                size,
                usage,
                mapped_at_creation: false,
            })
        };
        let endpoint = BufferUsages::STORAGE | BufferUsages::COPY_SRC;
        let endpoints = [
            buffer("Endpoint 0", field_bytes, endpoint | BufferUsages::COPY_DST),
            buffer("Endpoint 1", field_bytes, endpoint),
        ];
        let residual = buffer(
            "RK4 compensation",
            field_bytes,
            BufferUsages::STORAGE | BufferUsages::COPY_DST,
        );
        let params = buffer(
            "Gray–Scott parameters",
            u64::from(self.uniform_stride) + u64::from(RECORD_BYTES),
            BufferUsages::UNIFORM | BufferUsages::COPY_DST,
        );
        // Neighboring workgroups still need the original concentrations.
        // Only the residual is updated in place, once by each cell's owner.
        let directions = [0, 1].map(|i| {
            let group = self.device.create_bind_group(&BindGroupDescriptor {
                label: Some("Gray–Scott"),
                layout: &self.layout,
                entries: &[
                    BindGroupEntry {
                        binding: 0,
                        resource: endpoints[i].as_entire_binding(),
                    },
                    BindGroupEntry {
                        binding: 1,
                        resource: endpoints[1 - i].as_entire_binding(),
                    },
                    BindGroupEntry {
                        binding: 2,
                        resource: BindingResource::Buffer(BufferBinding {
                            buffer: &params,
                            offset: 0,
                            size: BufferSize::new(u64::from(RECORD_BYTES)),
                        }),
                    },
                    BindGroupEntry {
                        binding: 5,
                        resource: residual.as_entire_binding(),
                    },
                ],
            });
            (self.pipelines[i].clone(), group)
        });
        let mut sim = GpuSim {
            device: self.device.clone(),
            queue: self.queue.clone(),
            uniform_stride: self.uniform_stride,
            model,
            coefficients,
            pitch,
            endpoints,
            residual,
            params,
            directions,
            current: 0,
        };
        sim.upload(bytes);
        check_creation(scopes).await?;
        Ok(sim)
    }
}

fn encode_state(
    model: Model,
    initial: InitialState<'_>,
    pitch: usize,
) -> Result<Vec<u8>, &'static str> {
    let field = initial.resolve(model)?;
    let grid = model.grid;
    if field.len() != grid.width * grid.height {
        return Err("expected one concentration pair per cell");
    }
    let mut bytes = Vec::new();
    bytes
        .try_reserve_exact(pitch * grid.height * CELL_BYTES)
        .map_err(|_| "cannot allocate concentration upload")?;
    let padding = (pitch - grid.width) * CELL_BYTES;
    for row in field.chunks_exact(grid.width) {
        for &value in row.iter().flatten() {
            let v = value as f32;
            // Preserve representable subnormals for exact transfers. GPU
            // arithmetic may flush them to zero during subsequent integration.
            if !v.is_finite() || (value != 0.0 && v == 0.0) {
                return Err("concentration is nonfinite or outside FP32 range");
            }
            bytes.extend_from_slice(&v.to_le_bytes());
        }
        bytes.resize(bytes.len() + padding, 0);
    }
    Ok(bytes)
}

/// One independent trajectory. Only explicit snapshots move results to the CPU.
pub struct GpuSim {
    device: Device,
    queue: Arc<Queue>,
    uniform_stride: u32,
    model: Model,
    coefficients: GpuCoefficients,
    pitch: usize,
    endpoints: [Buffer; 2],
    residual: Buffer,
    params: Buffer,
    // Indexed by the source endpoint for a complete RK4 step.
    directions: [(ComputePipeline, BindGroup); 2],
    // Latest submitted endpoint. Completion belongs to each Submission.
    current: usize,
}

/// Read-only access to the latest submitted concentrations. Submit all reads
/// on the simulation's queue before releasing the selection.
pub struct Endpoint<'a> {
    pub(super) cells: &'a Buffer,
    pub(super) queue: &'a Arc<Queue>,
    pub(super) grid: Grid,
    /// Row stride in FP32 [A, B] pairs, including padding.
    pub(super) pitch: u32,
    pub(super) coefficients: GpuCoefficients,
    /// Canonical rates for equilibrium references.
    pub(super) rates: Rates,
}

impl GpuSim {
    #[cfg(not(target_arch = "wasm32"))]
    pub(super) fn poll(&self, errors: &std::sync::OnceLock<String>) {
        if let Err(error) = self.device.poll(PollType::Poll) {
            errors.get_or_init(|| format!("GPU poll failed: {error}"));
        }
    }

    pub(super) fn endpoint(&self) -> Endpoint<'_> {
        Endpoint {
            cells: &self.endpoints[self.current],
            queue: &self.queue,
            grid: self.model.grid,
            pitch: self.pitch as u32,
            coefficients: self.coefficients,
            rates: self.model.rates,
        }
    }

    pub fn model(&self) -> Model {
        self.model
    }

    pub fn coefficients(&self) -> GpuCoefficients {
        self.coefficients
    }

    /// Validate before enqueuing a fresh trajectory. Prior submissions and
    /// snapshots retain their own notifications and results. Replacement
    /// clears compensation, so concentrations alone cannot resume an exact
    /// compensated trajectory.
    pub fn replace(&mut self, initial: InitialState<'_>) -> Result<(), &'static str> {
        let bytes = encode_state(self.model, initial, self.pitch)?;
        self.upload(bytes);
        Ok(())
    }

    fn upload(&mut self, bytes: Vec<u8>) {
        // Endpoint one will be overwritten before its next use as a source.
        self.queue.write_buffer(&self.endpoints[0], 0, &bytes);
        let mut encoder = self.device.create_command_encoder(&Default::default());
        encoder.clear_buffer(&self.residual, 0, None);
        self.queue.submit([encoder.finish()]);
        self.current = 0;
    }

    /// Submit one compute pass without waiting for earlier work or reading
    /// back results. The caller chooses batch size and outstanding depth.
    pub fn submit(&mut self, batch: StepBatch) -> Result<Submission, &'static str> {
        let (dt, last) = batch.timesteps()?;
        let width = self.model.grid.width as u32;
        let height = self.model.grid.height as u32;
        let mut encoder = self.device.create_command_encoder(&Default::default());
        let mut current = self.current;
        {
            let mut pass = encoder.begin_compute_pass(&Default::default());
            let full = std::iter::repeat_n(0, batch.full_steps as usize);
            for offset in full.chain(last.map(|_| self.uniform_stride)) {
                let (pipeline, group) = &self.directions[current];
                pass.set_pipeline(pipeline);
                pass.set_bind_group(0, group, &[offset]);
                pass.dispatch_workgroups(width.div_ceil(TILE), height.div_ceil(TILE), 1);
                current = 1 - current;
            }
        }
        // Writes precede this command buffer in queue order. Never overwrite
        // a record between dispatches in the same submission.
        let write = |offset, step: f32| {
            // WGSL Parameters: diffusion at 0, feed at 8, loss at 12,
            // dt at 16, pitch in cells at 20 and logical size at 24.
            let c = self.coefficients;
            let [a, b] = c.diffusion;
            let record = [
                a.to_bits(),
                b.to_bits(),
                c.f.to_bits(),
                c.loss.to_bits(),
                step.to_bits(),
                self.pitch as u32,
                width,
                height,
            ]
            .map(u32::to_le_bytes);
            self.queue
                .write_buffer(&self.params, offset, record.as_flattened());
        };
        if batch.full_steps != 0 {
            write(0, dt);
        }
        if let Some(step) = last {
            write(u64::from(self.uniform_stride), step);
        }
        let done = Arc::new(AtomicBool::new(false));
        let flag = done.clone();
        encoder.on_submitted_work_done(move || flag.store(true, Ordering::Relaxed));
        self.queue.submit([encoder.finish()]);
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
    /// This reads only the stored concentrations and leaves compensation
    /// intact. Later work may reuse either endpoint without waiting for retrieval.
    /// As with [Self::submit], the caller must check for device errors
    /// independently of the callback result.
    pub fn readback(&self) -> Readback {
        let endpoint = self.endpoint().cells;
        let size = endpoint.size();
        let device = &self.device;
        let buffer = device.create_buffer(&BufferDescriptor {
            label: Some("Gray–Scott snapshot"),
            size,
            usage: BufferUsages::MAP_READ | BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let mut encoder = device.create_command_encoder(&Default::default());
        encoder.copy_buffer_to_buffer(endpoint, 0, &buffer, 0, size);
        let (sender, ready) = mpsc::channel();
        encoder.map_buffer_on_submit(&buffer, MapMode::Read, .., move |result| {
            // The caller may have dropped an unwanted snapshot.
            let _ = sender.send(result);
        });
        let _index = self.queue.submit([encoder.finish()]);
        Readback {
            buffer: Some(buffer),
            grid: self.model.grid,
            pitch: self.pitch,
            ready,
            #[cfg(not(target_arch = "wasm32"))]
            device: device.clone(),
            #[cfg(not(target_arch = "wasm32"))]
            index: _index,
        }
    }
}

/// One submitted snapshot. Drive callbacks as for [Submission::is_complete].
pub struct Readback {
    buffer: Option<Buffer>,
    grid: Grid,
    pitch: usize,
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
        let width = self.grid.width;
        let mut cells = Vec::new();
        cells
            .try_reserve_exact(width * self.grid.height)
            .map_err(|_| "cannot allocate snapshot field")?;
        let data = buffer
            .get_mapped_range(..)
            .map_err(|error| error.to_string())?;
        for row in data.chunks_exact(self.pitch * CELL_BYTES) {
            let (words, _) = row[..width * CELL_BYTES].as_chunks::<4>();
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
