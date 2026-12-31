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

fn probe(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    endpoint: &Endpoint<'_>,
    table: &Coordinates,
    view: &Visualization,
) -> Vec<u8> {
    let (params, _) = table.uniforms(endpoint, view).unwrap();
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
    let inputs = [endpoint.cells, &axes, &uniform, &output];
    let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: None,
        layout: &pipeline.get_bind_group_layout(0),
        entries: &inputs
            .iter()
            .enumerate()
            .map(|(i, b)| wgpu::BindGroupEntry {
                binding: i as u32,
                resource: b.as_entire_binding(),
            })
            .collect::<Vec<_>>(),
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
    bytes.to_vec()
}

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
        let view = Visualization {
            field: observable.defaults(),
            ..Visualization::default()
        };
        let table = Camera {
            center: fraction.map(|t| 1.5 + t),
            extent: [1.; 2],
        }
        .coordinates(grid, [1; 2], Sampling::One, &device.limits(), Vec::new())
        .unwrap();
        let bytes = probe(device, queue, &endpoint, &table, &view);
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

#[test]
fn mathematical_band_edges() {
    let mut field = Observable::Concentration(Species::B).defaults();
    field.range = FieldRange::Window {
        low: 0.25,
        high: 0.75,
    };
    field.transform = Transform::Square;
    let cuts = band_edges(field, 0.5, false, 4).unwrap();
    assert_eq!(cuts[0], [0.5, 0.]);
    assert_eq!(cuts[1][0], (0.25 + 0.5 * 0.5f64.sqrt()) as f32);

    let rate = Observable::Rate(Species::B).defaults();
    let signed = band_edges(rate, 0.01, true, 4).unwrap();
    let v = (1e-5 * (0.5 * 1000f64.asinh()).sinh()) as f32;
    assert_eq!(signed[..3], [[-v, 0.], [0., 0.], [v, 0.]]);
    let shape = Observable::Shape(Species::B).defaults();
    let mag = band_edges(shape, 1., false, 4).unwrap();
    assert_eq!(mag[..3], [[0.25, 0.], [0.5, 0.], [0.75, 0.]]);
    let midpoint = 1. + 2f64.powi(-24);
    let low = midpoint - 2f64.powi(-50);
    let high = midpoint + 2f64.powi(-50);
    field.range = FieldRange::Window { low, high };
    field.transform = Transform::Linear;
    assert!(band_edges(field, high - low, false, 4).is_err());
}

#[test]
#[ignore = "requires native GPU hardware, run with just test-gpu"]
fn scientific_shading() {
    with_device(|device, queue| {
        let mut config = PRESETS[4].1;
        let grid = Grid {
            width: 263,
            height: 251,
        };
        config.grid = grid;
        let blue = config.rates.blue_equilibrium().unwrap()[1];
        let hi = blue as f32;
        let mut data = vec![[0.; 2]; grid.width * grid.height];
        for (index, pair) in data.iter_mut().enumerate() {
            let x = (index % grid.width) as i32;
            let y = (index / grid.width) as i32;
            let i = x % 32 - 16;
            let j = y % 32 - 16;
            pair[1] = match y {
                0..32 => {
                    0.25 + f64::from(match x / 32 {
                        2 => i * i + j * j,
                        3 => i * i - j * j,
                        _ => -i * i,
                    }) / 4096.
                }
                32..64 => f64::from(if x < 100 { hi.next_down() } else { hi }),
                64..96 => f64::from(x - 100) / 8.,
                144..180 => 0.25 + f64::from(i * i * i + 3 * i * i - 3 * j * j) / 32768.,
                _ => 0.25,
            };
        }
        let solver = block_on(GpuSolver::new(device, queue)).unwrap();
        let sim =
            block_on(solver.create_sim(config.model().unwrap(), InitialState::Explicit(&data)))
                .unwrap();
        let mut renderer = block_on(Renderer::new(&solver, Default::default())).unwrap();
        let mut image =
            block_on(renderer.output([32, 1], wgpu::TextureFormat::Rgba32Float)).unwrap();
        let mut row = |view: &Visualization, x: f64, y: f64, n| {
            let camera = Camera {
                center: [x + 15.5, y],
                extent: [32., 1.],
            };
            renderer
                .submit(sim.endpoint(), camera, n, view, &mut image)
                .unwrap();
            let bytes = device::pixels(device, queue, image.view().texture(), [0; 2], [32, 1]);
            bytes
                .as_chunks::<16>()
                .0
                .iter()
                .map(|p| {
                    p.as_chunks::<4>()
                        .0
                        .first_chunk::<3>()
                        .unwrap()
                        .map(f32::from_le_bytes)
                })
                .collect::<Vec<_>>()
        };
        use Sampling::*;
        let mut view = Visualization::default();
        view.style.palette = palettes::GRAYSCALE;
        let ramp = row(&view, 100.5, 80.5, One);
        assert_eq!(
            &ramp[..5],
            &[[0.; 3], [0.25; 3], [0.5; 3], [0.75; 3], [1.; 3]]
        );
        view.style.reversed = true;
        view.style.fill = Fill::Bands(4);
        let bands = row(&view, 100.5, 80.5, One);
        assert_eq!(bands[0], [1.; 3]);
        assert!((bands[1][0] - 2. / 3.).abs() < 1e-6);
        assert_eq!(bands[4], [0.; 3]);
        view.style.reversed = false;
        view.style.palette = palettes::INFERNO;
        view.style.fill = Fill::Continuous;
        let ramp = row(&view, 100.5, 80.5, One);
        for (i, want) in [(0, 0.001462 / 12.92), (2, 0.496_131_7), (4, 0.973_729_1)] {
            assert!((ramp[i][0] - want).abs() < 2e-6, "{ramp:?}");
        }

        // The blue threshold sits between adjacent FP32 values. Two of
        // four centered horizontal samples lie on each side of the cut.
        view.style.palette = palettes::GRAYSCALE;
        view.style.fill = Fill::Bands(2);
        view.field.range = FieldRange::Window {
            low: blue - 5e-10,
            high: blue + 5e-10,
        };
        assert_eq!(row(&view, 100., 48., Four)[0], [0.5; 3]);

        // Historical trace-free plateau. Phase-dependent rounding of
        // the Hessian used to put a quarter of these sites below zero.
        view.field = Observable::Shape(Species::B).defaults();
        view.field.confidence_midpoint = None;
        view.style.interpretation = Interpretation::Signed;
        view.style.background = Background::Custom([0.; 3]);
        let r = row(&view, 96.87, 10.64, Four);
        assert_eq!(&r[3..28], &[[1.; 3]; 25]);
        assert_eq!(row(&view, 100., 48., One)[0], [0.; 3]); // 1-D step inflection
        assert_eq!(row(&view, 100., 220., One)[0], [0.; 3]); // undefined

        // The cubic's trace crosses zero at i=0 with diagonal entries
        // ±6/32768. Setting Q₀ to that curvedness halves the upper band.
        let full = row(&view, 112.5, 168.5, One);
        assert_eq!(full[0], [1.; 3]);
        view.field.confidence_midpoint = Some(6. / 32768. * (263. * 251.) / (768. * 768.));
        let half = row(&view, 112.5, 168.5, One);
        assert!((half[0][0] - 0.5).abs() < 1e-5);
        assert_eq!(half[1], [0.; 3]);
    });
}
