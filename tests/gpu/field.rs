// Run in the library test target to use the private endpoint and host encoder.
use super::*;
use crate::rds::{Contours, Equilibrium, GpuSolver, InitialState, PRESETS};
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
    shading: bool,
) -> Vec<u8> {
    let (params, style) = table.uniforms(endpoint, view).unwrap();
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: None,
        source: wgpu::ShaderSource::Wgsl((if shading { RESOLVE } else { PROBE }).into()),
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
    let output = buffer(
        &vec![0; if shading { 32 * 16 } else { 8 }],
        U::STORAGE | U::COPY_SRC,
    );

    let mut inputs = vec![endpoint.cells.clone(), axes, uniform];
    if shading {
        inputs.push(buffer(style.as_flattened().as_flattened(), U::UNIFORM));
        inputs.push(buffer(&palettes::linear_stops(), U::STORAGE));
        inputs.push(buffer(
            include_bytes!("../../src/rds/coverage.f32le"),
            U::STORAGE,
        ));
    }
    inputs.push(output.clone());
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
        .coordinates(grid, [1; 2], Sampling::One, &view.style, &device.limits())
        .unwrap();
        let bytes = probe(device, queue, &endpoint, &table, &view, false);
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

const RESOLVE: &str = concat!(
    include_str!("../../src/rds/field.wgsl"),
    include_str!("../../src/rds/style.wgsl"),
    include_str!("../../src/rds/contours.wgsl"),
    "
    @group(0) @binding(6) var<storage, read_write> result: array<vec4f>;
    @compute @workgroup_size(32)
    fn probe(@builtin(global_invocation_id) id: vec3u) {
        result[id.x] = vec4f(resolve_pixel(vec2u(540u + id.x, 540u)), 1);
    }"
);

#[test]
fn mathematical_levels() {
    let mut field = Observable::Concentration(Species::B).defaults();
    field.range = FieldRange::Window {
        low: 0.25,
        high: 0.75,
    };
    field.transform = Transform::Square;
    let cuts = thresholds(field, 0.5, false, &Levels::Automatic(3)).unwrap();
    assert_eq!(cuts[0], [0.5, 0.]);
    assert_eq!(cuts[1][0], (0.25 + 0.5 * 0.5f64.sqrt()) as f32);
    let fixed = Levels::Explicit(vec![0.125, 0.0, -0.25]);
    let want = [[-0.25, 0.], [0., 0.], [0.125, 0.]];
    assert_eq!(thresholds(field, 0.5, false, &fixed).unwrap(), want);

    let rate = Observable::Rate(Species::B).defaults();
    let levels = |spec| thresholds(rate, 0.01, true, &spec);
    assert_eq!(levels(fixed).unwrap(), want);
    let signed = levels(Levels::Automatic(3)).unwrap();
    let v = (1e-5 * (0.5 * 1000f64.asinh()).sinh()) as f32;
    assert_eq!(signed, [[-v, 0.], [0., 0.], [v, 0.]]);
    let shape = Observable::Shape(Species::B).defaults();
    let spec = Levels::Automatic(3);
    let mag = thresholds(shape, 1., false, &spec).unwrap();
    assert_eq!(
        mag,
        [
            [-0.75, 0.],
            [-0.5, 0.],
            [-0.25, 0.],
            [0.25, 0.],
            [0.5, 0.],
            [0.75, 0.]
        ]
    );
    let midpoint = 1. + 2f64.powi(-24);
    let collapsed = Levels::Explicit(vec![midpoint.next_down(), midpoint.next_up()]);
    assert!(thresholds(field, 0.5, false, &collapsed).is_err());
    for invalid in [
        vec![],
        vec![0., -0.],
        vec![1., 1. + 1e-9],
        vec![f64::NAN],
        vec![1e-45],
        vec![1e40],
    ] {
        assert!(levels(Levels::Explicit(invalid)).is_err());
    }
    assert!(levels(Levels::Automatic(65)).is_err());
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
                96..144 => 0.25 + f64::from((x - 130) * (y - 120)) / 32768.,
                144..180 => 0.25 + f64::from(i * i * i + 3 * i * i - 3 * j * j) / 32768.,
                _ => 0.25,
            };
        }
        let solver = block_on(GpuSolver::new(device, queue)).unwrap();
        let sim =
            block_on(solver.create_sim(config.model().unwrap(), InitialState::Explicit(&data)))
                .unwrap();
        // A short row at unit scale, preserving the 1080-pixel thickness convention.
        let row = |view: &Visualization, x: f64, y: f64, n| {
            let table = Camera {
                center: [x - 0.5, y - 0.5],
                extent: [1080.; 2],
            }
            .coordinates(grid, [1080; 2], n, &view.style, &device.limits())
            .unwrap();
            let bytes = probe(device, queue, &sim.endpoint(), &table, view, true);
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
        // Three automatic lines should hit the same ramp transitions.
        view.style.contours = Some(Contours {
            levels: Levels::Automatic(3),
            color: [0.; 3],
            ..Contours::default()
        });
        let aligned = row(&view, 100.5, 80.5, One);
        assert_eq!(aligned[0], [1.; 3]);
        assert_eq!(&aligned[1..4], &[[0.; 3]; 3]);
        view.style.contours = None;
        view.style.reversed = false;
        view.style.palette = palettes::INFERNO;
        view.style.fill = Fill::Continuous;
        let ramp = row(&view, 100.5, 80.5, One);
        for (i, want) in [(0, 0.001462 / 12.92), (2, 0.496_131_7), (4, 0.973_729_1)] {
            assert!((ramp[i][0] - want).abs() < 2e-6, "{ramp:?}");
        }

        view.style.background = Background::Custom([0.; 3]);
        view.style.fill = Fill::Uniform;
        let ink = |levels, thickness| {
            Some(Contours {
                levels: Levels::Explicit(levels),
                thickness,
                color: [1.; 3],
                opacity: 1.,
            })
        };
        // At this vertex the old two-cut chord covered just 30/256.
        view.style.contours = ink(vec![0.25 + 0.0001 / 32768.], 0.5);
        let saddle = row(&view, 130.5, 120.5, One);
        assert!((saddle[0][0] - 0.75).abs() <= 4. / 256.);
        // The blue level sits between adjacent FP32 values. Changing
        // the window cannot move or erase this explicit crossing.
        view.style.contours = ink(vec![blue], 0.5);
        let narrow = FieldRange::Window {
            low: blue - 5e-10,
            high: blue + 5e-10,
        };
        view.field.range = narrow;
        let line = row(&view, 100., 48., Four);
        assert!((line[0][0] - 0.5).abs() < 0.01);
        view.field.range = FieldRange::Window {
            low: 0.,
            high: 0.01,
        };
        assert_eq!(line, row(&view, 100., 48., Four));

        view.field = Observable::Shape(Species::B).defaults();
        view.field.confidence_midpoint = None;
        view.style.contours = ink(vec![-0.4, 0., 0.4], 4. / 3.);
        // Historical probe at row 2, columns 96..127. At 4x the
        // uncorrected constant Hessian filled the entire interior.
        for n in [One, Four] {
            let r = row(&view, 96.87, 10.64, n);
            assert!(r[3..28].iter().all(|p| *p == [0.; 3]));
            assert_eq!(r[1], [1.; 3]);
            if n == One {
                assert!((r[2][0] - 1. / 6.).abs() < 0.01);
            }
        }
        // The same trace-free plateau belongs entirely to the upper band at zero.
        let mut bands = Visualization {
            field: view.field,
            ..Visualization::default()
        };
        bands.style.palette = palettes::GRAYSCALE;
        bands.style.interpretation = Interpretation::Signed;
        bands.style.fill = Fill::Bands(2);
        let r = row(&bands, 96.87, 10.64, Four);
        assert_eq!(&r[3..28], &[[1.; 3]; 25]);

        view.style.contours = ink(vec![0.], 1.);
        assert_eq!(row(&view, 100., 48., One)[0], [0.; 3]); // 1-D step singularity
        assert_eq!(row(&view, 100., 220., One)[0], [0.; 3]); // undefined
        // The cubic's trace crosses zero at i=0 with diagonal entries
        // ±6/32768. Setting Q₀ to that curvedness halves the entire stroke.
        let full = row(&view, 112.5, 168.5, One);
        assert_eq!(full[0], [1.; 3]);
        view.field.confidence_midpoint = Some(6. / 32768. * (263. * 251.) / (768. * 768.));
        let half = row(&view, 112.5, 168.5, One);
        assert!((half[0][0] - 0.5).abs() < 1e-5);
        assert_eq!(half[1], [0.; 3]);
        view.field = Observable::Concentration(Species::B).defaults();
        view.style.contours = ink(vec![0.24, 0.25, 0.26], 1.5);
        view.style.contours.as_mut().unwrap().opacity = 0.375;
        assert_eq!(row(&view, 102.5, 80.5, Four)[0], [0.375; 3]);
    });
}
