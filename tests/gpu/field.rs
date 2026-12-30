// Run in the library test target to use the private endpoint and host encoder.
use super::*;
use crate::rds::{Equilibrium, GpuSolver, InitialState, PRESETS};
use std::sync::mpsc;
use wgpu::util::{BufferInitDescriptor, DeviceExt, DownloadBuffer};

#[path = "device.rs"]
mod device;
use device::{TIMEOUT, block_on, with_device};

const PROBE: &str = concat!(
    include_str!("../../src/rds/field.wgsl"),
    "
    @group(0) @binding(3) var<storage, read_write> result: vec2f;
    @compute @workgroup_size(1)
    fn probe() {
        let s = sample_field(vec2u(0));
        result = vec2f(s.raw, f32(s.status == VALID));
    }"
);

fn sample(
    observable: Observable,
    fraction: [f64; 2],
    taps: [f32; 16],
    expected: f64,
    tolerance: f64,
) {
    with_device(|device, queue| {
        let mut config = PRESETS[4].1;
        let grid = Grid {
            width: 263,
            height: 251,
        };
        config.grid = grid;
        let mut data = vec![[0.; 2]; grid.width * grid.height];
        for (i, v) in taps.into_iter().enumerate() {
            data[i / 4 * grid.width + i % 4][1] = f64::from(v);
        }
        let solver = block_on(GpuSolver::new(device, queue)).unwrap();
        let sim =
            block_on(solver.create_sim(config.model().unwrap(), InitialState::Explicit(&data)))
                .unwrap();
        let endpoint = sim.endpoint();
        let table = Camera {
            center: fraction.map(|t| 1.5 + t),
            extent: [1.; 2],
        }
        .coordinates(grid, [1; 2], [1; 2], [0; 2], &device.limits())
        .unwrap();
        let params = table.uniform(&endpoint, observable.defaults()).unwrap();

        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: None,
            source: wgpu::ShaderSource::Wgsl(PROBE.into()),
        });
        let pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: None,
            layout: None,
            module: &shader,
            entry_point: None,
            compilation_options: Default::default(),
            cache: None,
        });
        let buffer = |contents: &[u8], usage| {
            device.create_buffer_init(&BufferInitDescriptor {
                label: None,
                contents,
                usage,
            })
        };
        use wgpu::BufferUsages as U;
        let axes = buffer(&table.bytes, U::STORAGE);
        let uniform = buffer(params.as_flattened().as_flattened(), U::UNIFORM);
        let output = buffer(&[0; 8], U::STORAGE | U::COPY_SRC);
        let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout: &pipeline.get_bind_group_layout(0),
            entries: &[(0, endpoint.cells), (1, &axes), (2, &uniform), (3, &output)].map(
                |(binding, b)| wgpu::BindGroupEntry {
                    binding,
                    resource: b.as_entire_binding(),
                },
            ),
        });
        let mut encoder = device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_compute_pass(&Default::default());
            pass.set_pipeline(&pipeline);
            pass.set_bind_group(0, &group, &[]);
            pass.dispatch_workgroups(1, 1, 1);
        }
        queue.submit([encoder.finish()]);
        let (tx, rx) = mpsc::channel();
        DownloadBuffer::read_buffer(device, queue, &output.slice(..), move |r| {
            tx.send(r).unwrap()
        });
        device
            .poll(wgpu::PollType::Wait {
                submission_index: None,
                timeout: Some(TIMEOUT),
            })
            .unwrap();
        let bytes = rx.try_recv().unwrap().unwrap();
        let raw = f64::from(f32::from_le_bytes(bytes[..4].try_into().unwrap()));
        assert_eq!(&bytes[4..], &1f32.to_le_bytes());
        assert!(
            (raw - expected).abs() <= tolerance,
            "expected {expected}, got {raw}"
        );
    });
}

#[test]
#[ignore = "requires native GPU hardware, run with just test-gpu"]
fn weak_hessian() {
    // B coefficients at the worst failing 7B.3 crop pixel (21,46).
    // Direct FP64 spline basis derivatives give the shape below. Keep the
    // original angular tolerance, comfortably below the observed 1.69e-4 error.
    #[rustfmt::skip]
    let taps = [
        1048632970, 1048960779, 1049284952, 1049602495,
        1047735501, 1048391853, 1048811855, 1049136580,
        1046786329, 1047434437, 1048088744, 1048659747,
        1045854623, 1046485721, 1047129543, 1047780549,
    ].map(f32::from_bits);
    sample(
        Observable::Shape(Species::B),
        [0.82, 0.76],
        taps,
        0.29053143439698004,
        3e-5,
    );
}

#[test]
#[ignore = "requires native GPU hardware, run with just test-gpu"]
fn blue_deviation() {
    let blue = PRESETS[4].1.rates.blue_equilibrium().unwrap()[1];
    let hi = blue as f32;
    let mut taps = [hi; 16];
    taps[5] = hi.next_down();
    // Discarding the residual reverses this sub-ULP deviation. Allow a few
    // FP32 roundings of the tap differences, far below the residual itself.
    let expected = (3. * f64::from(taps[5]) + 5. * f64::from(hi)) / 8. - blue;
    assert!(expected > 0.);
    sample(
        Observable::Deviation(Species::B, Equilibrium::Blue),
        [0.625, 0.],
        taps,
        expected,
        2e-14,
    );
}
