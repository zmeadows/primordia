use std::sync::mpsc;
use std::task::{Context, Poll, Waker};
use std::time::{Duration, Instant};

pub(super) const TIMEOUT: Duration = Duration::from_secs(30);

// Native wgpu creation futures normally resolve on the first poll.
pub(super) fn block_on<T>(future: impl Future<Output = T>) -> T {
    let mut future = std::pin::pin!(future);
    let start = Instant::now();
    loop {
        if let Poll::Ready(result) = future
            .as_mut()
            .poll(&mut Context::from_waker(Waker::noop()))
        {
            return result;
        }
        assert!(start.elapsed() < TIMEOUT, "GPU initialization timed out");
        std::thread::yield_now();
    }
}

pub(super) fn with_device(test: impl FnOnce(&wgpu::Device, &wgpu::Queue)) {
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
    let adapter = block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        power_preference: wgpu::PowerPreference::HighPerformance,
        ..Default::default()
    }))
    .expect("GPU tests require a native hardware adapter");
    let info = adapter.get_info();
    eprintln!("{info:?}");
    assert!(
        matches!(
            info.device_type,
            wgpu::DeviceType::DiscreteGpu | wgpu::DeviceType::IntegratedGpu
        ),
        "GPU tests require hardware"
    );
    let (device, queue) = block_on(adapter.request_device(&Default::default())).unwrap();
    // Keep wgpu's default panic on uncaptured errors. Completion alone
    // doesn't establish success if the device was lost.
    let (send, lost) = mpsc::channel();
    device.set_device_lost_callback(move |reason, message| {
        let _ = send.send((reason, message));
    });
    test(&device, &queue);
    device
        .poll(wgpu::PollType::Wait {
            submission_index: None,
            timeout: Some(TIMEOUT),
        })
        .unwrap();
    if let Ok(error) = lost.try_recv() {
        panic!("device lost {error:?}");
    }
}

pub(super) fn pixels(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    texture: &wgpu::Texture,
    [x, y]: [u32; 2],
    [width, height]: [u32; 2],
) -> Vec<u8> {
    use wgpu::*;
    let row = width * texture.format().block_copy_size(None).unwrap();
    let pitch = row.next_multiple_of(COPY_BYTES_PER_ROW_ALIGNMENT);
    let buffer = device.create_buffer(&BufferDescriptor {
        label: None,
        size: u64::from(pitch) * u64::from(height),
        usage: BufferUsages::MAP_READ | BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    let mut encoder = device.create_command_encoder(&Default::default());
    let mut source = texture.as_image_copy();
    source.origin = Origin3d { x, y, z: 0 };
    encoder.copy_texture_to_buffer(
        source,
        TexelCopyBufferInfo {
            buffer: &buffer,
            layout: TexelCopyBufferLayout {
                bytes_per_row: Some(pitch),
                ..Default::default()
            },
        },
        Extent3d {
            width,
            height,
            depth_or_array_layers: 1,
        },
    );
    let (tx, rx) = mpsc::channel();
    encoder.map_buffer_on_submit(&buffer, MapMode::Read, .., move |r| tx.send(r).unwrap());
    let index = queue.submit([encoder.finish()]);
    device
        .poll(PollType::Wait {
            submission_index: Some(index),
            timeout: Some(TIMEOUT),
        })
        .unwrap();
    rx.try_recv().unwrap().unwrap();
    let data = buffer.get_mapped_range(..).unwrap();
    data.chunks_exact(pitch as usize)
        .flat_map(|line| &line[..row as usize])
        .copied()
        .collect()
}
