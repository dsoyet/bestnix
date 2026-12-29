use std::{env, error::Error, sync::mpsc, time::Instant};
use wgpu::*;

type Result<T> = std::result::Result<T, Box<dyn Error>>;

fn select_adapter(pci: &str, expected: Option<&str>) -> Result<(Adapter, String)> {
    let instance = Instance::new(&InstanceDescriptor {
        backends: Backends::DX12,
        ..Default::default()
    });
    for adapter in instance.enumerate_adapters(Backends::DX12) {
        let info = adapter.get_info();
        if info.device_type == DeviceType::Cpu
            || format!("{:04x}:{:04x}", info.vendor, info.device) != pci
        {
            continue;
        }
        // SAFETY: The HAL guard keeps this DXGI adapter alive for a read-only query.
        let desc = unsafe {
            adapter
                .as_hal::<hal::api::Dx12>()
                .ok_or("missing DX12 adapter")?
                .raw_adapter()
                .GetDesc1()?
        };
        if desc.Flags & 2 != 0 || (desc.VendorId, desc.DeviceId) != (info.vendor, info.device) {
            continue; // DXGI_ADAPTER_FLAG_SOFTWARE or inconsistent device identity
        }
        let id = desc.AdapterLuid;
        let luid = format!("{:08x}{:08x}", id.HighPart as u32, id.LowPart);
        if expected.is_none_or(|value| value.eq_ignore_ascii_case(&luid)) {
            return Ok((adapter, luid));
        }
    }
    Err(format!("no matching hardware adapter for {pci} LUID={expected:?}").into())
}

fn render(adapter: &Adapter, rounds: u32, seed: u32) -> Result<Vec<f64>> {
    let (device, queue) = pollster::block_on(adapter.request_device(&DeviceDescriptor::default()))?;
    let shader = device.create_shader_module(include_wgsl!("pattern.wgsl"));
    let format = TextureFormat::Rgba8Uint;
    let pipeline = device.create_render_pipeline(&RenderPipelineDescriptor {
        label: None,
        layout: None,
        vertex: VertexState {
            module: &shader,
            entry_point: None,
            compilation_options: Default::default(),
            buffers: &[],
        },
        primitive: Default::default(),
        depth_stencil: None,
        multisample: Default::default(),
        fragment: Some(FragmentState {
            module: &shader,
            entry_point: None,
            compilation_options: Default::default(),
            targets: &[Some(format.into())],
        }),
        multiview: None,
        cache: None,
    });
    let size = Extent3d {
        width: 64,
        height: 64,
        depth_or_array_layers: 1,
    };
    let texture = device.create_texture(&TextureDescriptor {
        label: None,
        size,
        mip_level_count: 1,
        sample_count: 1,
        dimension: TextureDimension::D2,
        format,
        usage: TextureUsages::RENDER_ATTACHMENT | TextureUsages::COPY_SRC,
        view_formats: &[],
    });
    let view = texture.create_view(&Default::default());
    let staging = device.create_buffer(&BufferDescriptor {
        label: None,
        size: 64 * 64 * 4,
        usage: BufferUsages::COPY_DST | BufferUsages::MAP_READ,
        mapped_at_creation: false,
    });
    let mut elapsed = Vec::new();
    for round in 0..rounds {
        let start = Instant::now();
        let frame = ((u64::from(seed) + u64::from(round)) % u64::from(u32::MAX)) as u32;
        let mut encoder = device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_render_pass(&RenderPassDescriptor {
                color_attachments: &[Some(RenderPassColorAttachment {
                    view: &view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: Operations {
                        load: LoadOp::Clear(Color::TRANSPARENT),
                        store: StoreOp::Store,
                    },
                })],
                ..Default::default()
            });
            pass.set_pipeline(&pipeline);
            pass.draw(0..3, frame..frame + 1);
        }
        encoder.copy_texture_to_buffer(
            texture.as_image_copy(),
            TexelCopyBufferInfo {
                buffer: &staging,
                layout: TexelCopyBufferLayout {
                    bytes_per_row: Some(256),
                    ..Default::default()
                },
            },
            size,
        );
        queue.submit([encoder.finish()]);
        let slice = staging.slice(..);
        let (tx, rx) = mpsc::channel();
        slice.map_async(MapMode::Read, move |result| tx.send(result).unwrap());
        device.poll(PollType::Wait)?;
        rx.recv()??;
        for (i, pixel) in slice.get_mapped_range().chunks_exact(4).enumerate() {
            let expected = (frame ^ (i % 64) as u32 ^ (((i / 64) as u32) << 8)).to_le_bytes();
            if pixel != expected {
                return Err(
                    format!("round {round} pixel {i}: {pixel:?}, expected {expected:?}").into(),
                );
            }
        }
        staging.unmap();
        elapsed.push(start.elapsed().as_secs_f64() * 1000.);
    }
    Ok(elapsed)
}

fn main() -> Result<()> {
    let args: Vec<_> = env::args().collect();
    if !(2..=5).contains(&args.len()) {
        return Err("usage: wgpu-probe.exe 8086:a7a0 [rounds] [seed] [DXGI-LUID-16hex]".into());
    }
    let pci = args[1].to_ascii_lowercase();
    let rounds = args.get(2).map_or(Ok(1), |s| s.parse())?;
    let seed = args.get(3).map_or(Ok(0), |s| s.parse())?;
    if rounds == 0 {
        return Err("rounds must be positive".into());
    }
    let (adapter, luid) = select_adapter(&pci, args.get(4).map(String::as_str))?;
    let mut ms = render(&adapter, rounds, seed)?;
    let mean = ms.iter().sum::<f64>() / ms.len() as f64;
    ms.sort_unstable_by(f64::total_cmp);
    let percentile = |p: usize| ms[(ms.len() * p).div_ceil(100) - 1];
    println!(
        r#"{{"api":"wgpu","status":"PASS","pci":"{pci}","luid":"{luid}","rounds":{rounds},"seed":{seed},"mean_ms":{mean:.6},"p95_ms":{:.6},"p99_ms":{:.6}}}"#,
        percentile(95),
        percentile(99)
    );
    Ok(())
}
