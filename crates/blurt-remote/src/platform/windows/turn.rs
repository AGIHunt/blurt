//! The picture of a monitor turned in Windows' display settings, upright. Desktop Duplication gives the panel's own picture
//! (geometry.rs `Turn`), so a monitor standing on its side for code came out lying down and squeezed into the upright shape. One draw
//! on the GPU, pixel for pixel, before anything else sees the frame: the crop, the dirty regions, the pointer and the size the phone is told
//! are then all in the desktop's own directions. A shader rather than the video processor's rotation, which is optional in
//! drivers and missing on WARP.

use ::windows::core::{Interface, PCSTR};
use ::windows::Win32::Graphics::Direct3D::Fxc::D3DCompile;
use ::windows::Win32::Graphics::Direct3D::{ID3DBlob, D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST};
use ::windows::Win32::Graphics::Direct3D11::*;
use ::windows::Win32::Graphics::Dxgi::Common::{DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_SAMPLE_DESC};

use super::geometry::Turn;

pub struct Turner {
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    vertex: ID3D11VertexShader,
    pixel: ID3D11PixelShader,
    out: ID3D11Texture2D,
    target: ID3D11RenderTargetView,
    pub turn: Turn,
    /// the panel's picture
    pub from: (u32, u32),
    /// upright
    pub to: (u32, u32),
}

fn compile(source: &str, target: PCSTR) -> Result<Vec<u8>, String> {
    let mut code: Option<ID3DBlob> = None;
    let mut errors: Option<ID3DBlob> = None;
    let bytes = |b: &ID3DBlob| unsafe { std::slice::from_raw_parts(b.GetBufferPointer() as *const u8, b.GetBufferSize()).to_vec() };
    unsafe {
        D3DCompile(
            source.as_ptr() as *const _,
            source.len(),
            PCSTR::null(),
            None,
            None,
            ::windows::core::s!("main"),
            target,
            0,
            0,
            &mut code,
            Some(&mut errors),
        )
    }
    .map_err(|e| format!("shader: {e} {}", errors.as_ref().map(|b| String::from_utf8_lossy(&bytes(b)).into_owned()).unwrap_or_default()))?;
    code.as_ref().map(bytes).ok_or_else(|| "shader: no code".into())
}

/// One triangle over the whole target.
const VERTEX: &str = "float4 main(uint id : SV_VertexID) : SV_Position {
    float2 uv = float2((id << 1) & 2, id & 2);
    return float4(uv * float2(2, -2) + float2(-1, 1), 0, 1);
}";

fn pixel_source(turn: Turn) -> String {
    let (sx, sy) = turn.expressions();
    format!(
        "Texture2D<float4> panel : register(t0);
float4 main(float4 at : SV_Position) : SV_Target {{
    uint uw, uh;
    panel.GetDimensions(uw, uh);
    int w = (int)uw, h = (int)uh, x = (int)at.x, y = (int)at.y;
    return float4(panel.Load(int3({sx}, {sy}, 0)).rgb, 1);
}}"
    )
}

impl Turner {
    pub fn new(device: &ID3D11Device, turn: Turn, w: u32, h: u32) -> Result<Turner, String> {
        let e = |what: &str, err: ::windows::core::Error| format!("turning the picture ({what}): {err}");
        let context = unsafe { device.GetImmediateContext() }.map_err(|x| e("context", x))?;
        let vs = compile(VERTEX, ::windows::core::s!("vs_4_0"))?;
        let ps = compile(&pixel_source(turn), ::windows::core::s!("ps_4_0"))?;
        let (mut vertex, mut pixel, mut out, mut target) = (None, None, None, None);
        let to = turn.size(w, h);
        let desc = D3D11_TEXTURE2D_DESC {
            Width: to.0,
            Height: to.1,
            MipLevels: 1,
            ArraySize: 1,
            Format: DXGI_FORMAT_B8G8R8A8_UNORM,
            SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
            Usage: D3D11_USAGE_DEFAULT,
            BindFlags: (D3D11_BIND_RENDER_TARGET.0 | D3D11_BIND_SHADER_RESOURCE.0) as u32,
            ..Default::default()
        };
        unsafe {
            device.CreateVertexShader(&vs, None, Some(&mut vertex)).map_err(|x| e("vertex shader", x))?;
            device.CreatePixelShader(&ps, None, Some(&mut pixel)).map_err(|x| e("pixel shader", x))?;
            device.CreateTexture2D(&desc, None, Some(&mut out)).map_err(|x| e("texture", x))?;
        }
        let out: ID3D11Texture2D = out.ok_or("turning the picture: no texture")?;
        unsafe { device.CreateRenderTargetView(&out, None, Some(&mut target)) }.map_err(|x| e("target", x))?;
        Ok(Turner {
            device: device.clone(),
            context,
            vertex: vertex.ok_or("turning the picture: no vertex shader")?,
            pixel: pixel.ok_or("turning the picture: no pixel shader")?,
            out,
            target: target.ok_or("turning the picture: no target")?,
            turn,
            from: (w, h),
            to,
        })
    }

    /// `panel` upright, in this turner's own texture (good until the next call).
    pub fn upright(&self, panel: &ID3D11Texture2D) -> Result<ID3D11Texture2D, String> {
        let mut view = None;
        unsafe { self.device.CreateShaderResourceView(panel, None, Some(&mut view)) }.map_err(|e| format!("turning the picture (view): {e}"))?;
        // the encoder's threads share the immediate context: the whole draw in one piece
        let lock = self.device.cast::<ID3D11Multithread>().ok();
        let c = &self.context;
        unsafe {
            if let Some(l) = &lock {
                l.Enter();
            }
            c.IASetInputLayout(None);
            c.IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
            c.VSSetShader(&self.vertex, None);
            c.PSSetShader(&self.pixel, None);
            c.PSSetShaderResources(0, Some(&[view]));
            c.RSSetState(None);
            c.RSSetViewports(Some(&[D3D11_VIEWPORT {
                TopLeftX: 0.0,
                TopLeftY: 0.0,
                Width: self.to.0 as f32,
                Height: self.to.1 as f32,
                MinDepth: 0.0,
                MaxDepth: 1.0,
            }]));
            c.OMSetBlendState(None, None, u32::MAX);
            c.OMSetDepthStencilState(None, 0);
            c.OMSetRenderTargets(Some(&[Some(self.target.clone())]), None);
            c.Draw(3, 0);
            // nothing of the OS's kept bound: its texture goes back right after
            c.PSSetShaderResources(0, Some(&[None]));
            c.OMSetRenderTargets(Some(&[None]), None);
            if let Some(l) = &lock {
                l.Leave();
            }
        }
        Ok(self.out.clone())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ::windows::Win32::Foundation::HMODULE;
    use ::windows::Win32::Graphics::Direct3D::D3D_DRIVER_TYPE_WARP;

    /// The draw itself, on Microsoft's software Direct3D (any Windows has it, no monitor needed): every pixel comes from where geometry.rs says.
    #[test]
    fn the_gpu_turns_the_picture_as_the_geometry_says() {
        let (w, h) = (37u32, 23u32);
        let mut device = None;
        unsafe {
            D3D11CreateDevice(None, D3D_DRIVER_TYPE_WARP, HMODULE::default(), D3D11_CREATE_DEVICE_BGRA_SUPPORT, None, D3D11_SDK_VERSION, Some(&mut device), None, None)
                .unwrap();
        }
        let device = device.unwrap();
        // blue: the column, green: the row
        let pixels: Vec<u8> = (0..h).flat_map(|y| (0..w).flat_map(move |x| [x as u8 * 5, y as u8 * 9, 200, 255])).collect();
        let desc = D3D11_TEXTURE2D_DESC {
            Width: w,
            Height: h,
            MipLevels: 1,
            ArraySize: 1,
            Format: DXGI_FORMAT_B8G8R8A8_UNORM,
            SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
            Usage: D3D11_USAGE_DEFAULT,
            BindFlags: D3D11_BIND_SHADER_RESOURCE.0 as u32,
            ..Default::default()
        };
        let data = D3D11_SUBRESOURCE_DATA { pSysMem: pixels.as_ptr() as *const _, SysMemPitch: w * 4, SysMemSlicePitch: 0 };
        let mut panel = None;
        unsafe { device.CreateTexture2D(&desc, Some(&data), Some(&mut panel)) }.unwrap();
        let panel = panel.unwrap();
        for turn in [Turn::Clockwise, Turn::Over, Turn::Anticlockwise] {
            let t = Turner::new(&device, turn, w, h).unwrap();
            let up = t.upright(&panel).unwrap();
            let mut d = D3D11_TEXTURE2D_DESC::default();
            unsafe { up.GetDesc(&mut d) };
            assert_eq!((d.Width, d.Height), turn.size(w, h), "{turn:?}");
            let read = D3D11_TEXTURE2D_DESC { Usage: D3D11_USAGE_STAGING, BindFlags: 0, CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32, ..d };
            let mut copy = None;
            unsafe { device.CreateTexture2D(&read, None, Some(&mut copy)) }.unwrap();
            let copy = copy.unwrap();
            let mut m = D3D11_MAPPED_SUBRESOURCE::default();
            unsafe {
                t.context.CopyResource(&copy, &up);
                t.context.Map(&copy, 0, D3D11_MAP_READ, 0, Some(&mut m)).unwrap();
            }
            for y in 0..d.Height {
                for x in 0..d.Width {
                    let got = unsafe { *((m.pData as *const u8).add((y * m.RowPitch + x * 4) as usize) as *const [u8; 4]) };
                    let (sx, sy) = turn.source(x as i32, y as i32, w as i32, h as i32);
                    assert_eq!(got, [sx as u8 * 5, sy as u8 * 9, 200, 255], "{turn:?} at {x},{y}");
                }
            }
            unsafe { t.context.Unmap(&copy, 0) };
        }
    }
}
