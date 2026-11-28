mod nvgpu_abi;

use core::num::NonZeroU32;
use core::ptr::{read_volatile, write_volatile};
use core::sync::atomic::{fence, Ordering};
use std::env;
use std::ffi::{c_void, CString};
use std::fs;
use std::mem::size_of;
use std::process::ExitCode;
use std::time::{Duration, Instant};

use nv_rs_core::channels::{GpEntry, HostFormat};
use nv_rs_core::compute::gv100;
use nv_rs_core::gpu::chip_arch::{self, ArchFamily, MmuFormat, TegraSocId};
use nv_rs_core::gpu::gr_golden::method_class_kind;
use nv_rs_core::gpu::gv11b_fw;
use nv_rs_core::mmu;

use nvgpu_abi::*;

#[inline]
fn cpu_dsb_sy() {
    fence(Ordering::SeqCst);
    #[cfg(target_arch = "aarch64")]
    unsafe {
        core::arch::asm!("dsb sy", options(nostack, preserves_flags));
    }
}

#[inline]
fn cpu_dmb_ld() {
    fence(Ordering::Acquire);
    #[cfg(target_arch = "aarch64")]
    unsafe {
        core::arch::asm!("dmb ld", options(nostack, preserves_flags));
    }
}

fn open_dev(path: &str, flags: i32) -> Result<i32, String> {
    let cpath = CString::new(path).map_err(|e| format!("invalid path {path}: {e}"))?;
    let fd = unsafe { open(cpath.as_ptr() as *const u8, flags) };
    if fd < 0 {
        let err = last_errno();
        return Err(format!("open({path}) failed: errno={err}"));
    }
    Ok(fd)
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum NvmapAllocDialect {
    R35,
    R36,
    R39,
}

impl NvmapAllocDialect {
    fn label(self) -> &'static str {
        match self {
            Self::R35 => "R35 (16 B)",
            Self::R36 => "R36 (20 B)",
            Self::R39 => "R39 (32 B)",
        }
    }
}

struct NvmapBuffer {
    handle: u32,
    dmabuf_fd: i32,
    size: usize,
    cpu: *mut u8,
    gpu_va: Option<u64>,
}

impl NvmapBuffer {
    fn alloc(
        nvmap_fd: i32,
        size: usize,
        nvmap_flags: u32,
        dialect: &mut Option<NvmapAllocDialect>,
    ) -> Result<Self, String> {
        let mut create = NvmapCreateHandle {
            size_or_fd: size as u32,
            handle: 0,
        };
        xioctl(nvmap_fd, NVMAP_IOC_CREATE, &mut create)
            .map_err(|e| format!("NVMAP_IOC_CREATE({size}) failed: errno={e}"))?;
        let handle = create.handle;

        let alloc_res = alloc_handle_with_probe(nvmap_fd, handle, nvmap_flags, dialect);
        if let Err(e) = alloc_res {
            let _ = xioctl_val(nvmap_fd, NVMAP_IOC_FREE, handle as u64);
            return Err(e);
        }

        let mut get_fd = NvmapCreateHandle {
            size_or_fd: 0,
            handle,
        };
        if let Err(e) = xioctl(nvmap_fd, NVMAP_IOC_GET_FD, &mut get_fd) {
            let _ = xioctl_val(nvmap_fd, NVMAP_IOC_FREE, handle as u64);
            return Err(format!("NVMAP_IOC_GET_FD failed: errno={e}"));
        }
        let dmabuf_fd = get_fd.size_or_fd as i32;

        let mapped = unsafe {
            mmap(
                core::ptr::null_mut(),
                size,
                PROT_READ | PROT_WRITE,
                MAP_SHARED,
                dmabuf_fd,
                0,
            )
        };
        if mapped == MAP_FAILED {
            let err = last_errno();
            unsafe { close(dmabuf_fd) };
            let _ = xioctl_val(nvmap_fd, NVMAP_IOC_FREE, handle as u64);
            return Err(format!("mmap(dmabuf_fd={dmabuf_fd}) failed: errno={err}"));
        }

        Ok(Self {
            handle,
            dmabuf_fd,
            size,
            cpu: mapped as *mut u8,
            gpu_va: None,
        })
    }

    fn map_gpu(&mut self, as_fd: i32, map_flags: u32, va: u64) -> Result<(), String> {
        let mut args = NvgpuAsMapBufferExArgs {
            flags: map_flags,
            compr_kind: NVGPU_KIND_INVALID,
            incompr_kind: 0,
            dmabuf_fd: self.dmabuf_fd as u32,
            page_size: 4096,
            buffer_offset: 0,
            mapping_size: self.size as u64,
            offset: va,
        };
        xioctl(as_fd, NVGPU_AS_IOCTL_MAP_BUFFER_EX, &mut args)
            .map_err(|e| format!("MAP_BUFFER_EX(va=0x{va:x}, flags=0x{map_flags:x}) failed: errno={e}"))?;
        self.gpu_va = Some(va);
        Ok(())
    }

    fn write_u32_words(&self, byte_offset: usize, words: &[u32]) {
        assert!(byte_offset + words.len() * 4 <= self.size);
        let dst = unsafe { self.cpu.add(byte_offset) as *mut u32 };
        for (i, &w) in words.iter().enumerate() {
            unsafe { write_volatile(dst.add(i), w) };
        }
    }

    fn write_bytes(&self, byte_offset: usize, bytes: &[u8]) {
        assert!(byte_offset + bytes.len() <= self.size);
        let dst = unsafe { self.cpu.add(byte_offset) };
        for (i, &b) in bytes.iter().enumerate() {
            unsafe { write_volatile(dst.add(i), b) };
        }
    }

    fn read_u32(&self, byte_offset: usize) -> u32 {
        assert!(byte_offset + 4 <= self.size);
        unsafe { read_volatile(self.cpu.add(byte_offset) as *const u32) }
    }

    fn write_u32(&self, byte_offset: usize, val: u32) {
        assert!(byte_offset + 4 <= self.size);
        unsafe { write_volatile(self.cpu.add(byte_offset) as *mut u32, val) };
    }

    fn write_u64(&self, byte_offset: usize, val: u64) {
        assert!(byte_offset + 8 <= self.size);
        unsafe { write_volatile(self.cpu.add(byte_offset) as *mut u64, val) };
    }

    fn teardown(&mut self, nvmap_fd: i32, as_fd: i32) {
        if let Some(va) = self.gpu_va.take() {
            let mut unmap = NvgpuAsUnmapBufferArgs { offset: va };
            let _ = xioctl(as_fd, NVGPU_AS_IOCTL_UNMAP_BUFFER, &mut unmap);
        }
        if !self.cpu.is_null() {
            unsafe { munmap(self.cpu as *mut c_void, self.size) };
            self.cpu = core::ptr::null_mut();
        }
        if self.dmabuf_fd >= 0 {
            unsafe { close(self.dmabuf_fd) };
            self.dmabuf_fd = -1;
        }
        if self.handle != 0 {
            let _ = xioctl_val(nvmap_fd, NVMAP_IOC_FREE, self.handle as u64);
            self.handle = 0;
        }
    }
}

fn alloc_handle_with_probe(
    nvmap_fd: i32,
    handle: u32,
    flags: u32,
    dialect: &mut Option<NvmapAllocDialect>,
) -> Result<(), String> {
    let candidates = match *dialect {
        Some(d) => vec![d],
        None => vec![
            NvmapAllocDialect::R36,
            NvmapAllocDialect::R35,
            NvmapAllocDialect::R39,
        ],
    };

    let mut last_err = ENOTTY;
    for cand in candidates {
        let rc = match cand {
            NvmapAllocDialect::R36 => {
                let mut a = NvmapAllocHandleR36 {
                    handle,
                    heap_mask: NVMAP_HEAP_IOVMM,
                    flags,
                    align: 4096,
                    numa_nid: -1,
                };
                xioctl(nvmap_fd, NVMAP_IOC_ALLOC_R36, &mut a)
            }
            NvmapAllocDialect::R35 => {
                let mut a = NvmapAllocHandleR35 {
                    handle,
                    heap_mask: NVMAP_HEAP_IOVMM,
                    flags,
                    align: 4096,
                };
                xioctl(nvmap_fd, NVMAP_IOC_ALLOC_R35, &mut a)
            }
            NvmapAllocDialect::R39 => {
                let mut a = NvmapAllocHandleR39 {
                    handle,
                    heap_mask: NVMAP_HEAP_IOVMM,
                    flags,
                    align: 4096,
                    numa_nid: -1,
                    pad: 0,
                    va: 0,
                };
                xioctl(nvmap_fd, NVMAP_IOC_ALLOC_R39, &mut a)
            }
        };
        match rc {
            Ok(()) => {
                *dialect = Some(cand);
                return Ok(());
            }
            Err(ENOTTY) => {
                last_err = ENOTTY;
                continue;
            }
            Err(e) => {
                return Err(format!("NVMAP_IOC_ALLOC({}) failed: errno={e}", cand.label()));
            }
        }
    }
    Err(format!("NVMAP_IOC_ALLOC failed on all dialects: errno={last_err}"))
}

fn run_gate1(ctrl_fd: i32) -> Result<GpuCharsSummary, String> {
    let mut raw = [0u8; 512];
    let mut req = NvgpuGpuGetCharacteristics {
        buf_size: raw.len() as u64,
        buf_addr: raw.as_mut_ptr() as u64,
    };
    xioctl(ctrl_fd, NVGPU_GPU_IOCTL_GET_CHARACTERISTICS, &mut req)
        .map_err(|e| format!("GET_CHARACTERISTICS failed: errno={e}"))?;

    let chars = if req.buf_size >= size_of::<NvgpuGpuCharacteristicsR36>() as u64 {
        let mut c = NvgpuGpuCharacteristicsR36::default();
        // SAFETY: `raw` holds at least `size_of::<NvgpuGpuCharacteristicsR36>()` bytes written by the kernel.
        unsafe {
            core::ptr::copy_nonoverlapping(
                raw.as_ptr(),
                (&mut c as *mut NvgpuGpuCharacteristicsR36) as *mut u8,
                size_of::<NvgpuGpuCharacteristicsR36>(),
            );
        }
        GpuCharsSummary {
            kernel_struct_bytes: req.buf_size,
            arch: c.arch,
            impl_: c.impl_,
            rev: c.rev,
            num_gpc: c.num_gpc,
            num_tpc_per_gpc: c.num_tpc_per_gpc,
            flags: c.flags,
            twod_class: c.twod_class,
            threed_class: c.threed_class,
            compute_class: c.compute_class,
            gpfifo_class: c.gpfifo_class,
            inline_to_memory_class: c.inline_to_memory_class,
            dma_copy_class: c.dma_copy_class,
            gpc_mask: c.gpc_mask,
            gpu_va_bit_count: c.gpu_va_bit_count,
            chipname: c.chipname,
        }
    } else {
        let mut c = NvgpuGpuCharacteristics::default();
        let copy_len = (req.buf_size as usize).min(size_of::<NvgpuGpuCharacteristics>());
        unsafe {
            core::ptr::copy_nonoverlapping(
                raw.as_ptr(),
                (&mut c as *mut NvgpuGpuCharacteristics) as *mut u8,
                copy_len,
            );
        }
        GpuCharsSummary {
            kernel_struct_bytes: req.buf_size,
            arch: c.arch,
            impl_: c.impl_,
            rev: c.rev,
            num_gpc: c.num_gpc,
            num_tpc_per_gpc: c.num_tpc_per_gpc,
            flags: c.flags,
            twod_class: c.twod_class,
            threed_class: c.threed_class,
            compute_class: c.compute_class,
            gpfifo_class: c.gpfifo_class,
            inline_to_memory_class: c.inline_to_memory_class,
            dma_copy_class: c.dma_copy_class,
            gpc_mask: c.gpc_mask,
            gpu_va_bit_count: c.gpu_va_bit_count,
            chipname: c.chipname,
        }
    };

    let chip_id = chars.arch + chars.impl_;
    let chipname_end = chars
        .chipname
        .iter()
        .position(|&b| b == 0)
        .unwrap_or(chars.chipname.len());
    let chipname = String::from_utf8_lossy(&chars.chipname[..chipname_end]);

    println!(
        "GATE 1: chip_id=0x{chip_id:x} (arch=0x{:x}, impl=0x{:x}, rev=0x{:x}, name={chipname}, \
         chars={}B) gpc={} tpc/gpc={} gpc_mask=0x{:x} va_bits={} flags=0x{:x}",
        chars.arch,
        chars.impl_,
        chars.rev,
        chars.kernel_struct_bytes,
        chars.num_gpc,
        chars.num_tpc_per_gpc,
        chars.gpc_mask,
        chars.gpu_va_bit_count,
        chars.flags
    );
    println!(
        "        classes: compute=0x{:04x} 3d=0x{:04x} gpfifo=0x{:04x} copy=0x{:04x} 2d=0x{:04x} i2m=0x{:04x}",
        chars.compute_class,
        chars.threed_class,
        chars.gpfifo_class,
        chars.dma_copy_class,
        chars.twod_class,
        chars.inline_to_memory_class
    );
    println!(
        "        caps: USERMODE_SUBMIT={} IO_COHERENCE={} PARTIAL_MAPPINGS={} TSG={} R35_KIND_CTRL={}",
        (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_USERMODE_SUBMIT) != 0,
        (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_IO_COHERENCE) != 0,
        (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_PARTIAL_MAPPINGS) != 0,
        (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_TSG) != 0,
        (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_MAP_DIRECT_KIND_CTRL) != 0,
    );

    if chars.arch != NVGPU_GPU_ARCH_GV110 || chars.impl_ != NVGPU_GPU_IMPL_GV11B || chip_id != GV11B_CHIP_ID {
        return Err(format!(
            "unexpected GPU identity: chip_id=0x{chip_id:x} (expected 0x{GV11B_CHIP_ID:x})"
        ));
    }
    if chars.compute_class != VOLTA_COMPUTE_A
        || chars.threed_class != VOLTA_A_3D
        || chars.gpfifo_class != VOLTA_CHANNEL_GPFIFO_A
        || chars.dma_copy_class != VOLTA_DMA_COPY_A
    {
        return Err("unexpected Volta class IDs from GET_CHARACTERISTICS".to_string());
    }

    // Cross-check against nv_rs_core::gpu::chip_arch and gr_golden::method_class_kind.
    let t194 = chip_arch::tegra_soc_profile(TegraSocId::T194);
    let compute_u16 = chars.compute_class as u16;
    let threed_u16 = chars.threed_class as u16;
    let gpfifo_u16 = chars.gpfifo_class as u16;
    let copy_u16 = chars.dma_copy_class as u16;

    if compute_u16 != t194.compute_class
        || threed_u16 != t194.three_d_class
        || gpfifo_u16 != t194.channel_class
        || copy_u16 != t194.copy_engine_class
    {
        return Err(format!(
            "nv_rs_core TegraSocId::T194 profile mismatch: expected ({:04x},{:04x},{:04x},{:04x})",
            t194.compute_class, t194.three_d_class, t194.channel_class, t194.copy_engine_class
        ));
    }
    if method_class_kind(compute_u16) != 3 {
        return Err(format!(
            "method_class_kind(0x{compute_u16:04x}) != 3"
        ));
    }
    if method_class_kind(threed_u16) != 0 {
        return Err(format!(
            "method_class_kind(0x{threed_u16:04x}) != 0"
        ));
    }
    if !chip_arch::is_gpfifo_class(gpfifo_u16) {
        return Err(format!("is_gpfifo_class(0x{gpfifo_u16:04x}) == false"));
    }
    if !chip_arch::is_copy_engine_class(copy_u16) {
        return Err(format!("is_copy_engine_class(0x{copy_u16:04x}) == false"));
    }
    let gv11b_prof = chip_arch::profile_for(0x15, 0xb)
        .ok_or_else(|| "profile_for(0x15, 0xb) returned None".to_string())?;
    if gv11b_prof.family != ArchFamily::Volta
        || gv11b_prof.mmu_format != MmuFormat::Ver2
        || gv11b_prof.gsp_supported
        || gv11b_prof.gsp_default
        || gv11b_prof.compute_class != compute_u16
        || t194.gsp_supported
    {
        return Err("profile_for(0x15, 0xb) / T194 non-GSP Volta mismatch".to_string());
    }
    let coh_pte = mmu::encode_pte(
        mmu::Architecture::VoltaIntegrated,
        mmu::Pte {
            address: 0x1_0000_0000,
            aperture: mmu::Aperture::SystemCoherent,
            protection: mmu::Protection::ReadWriteAtomic,
            cached: true,
            access_counters_disabled: false,
        },
        mmu::K4,
    )
    .map_err(|e| format!("VoltaIntegrated coherent encode_pte failed: {e:?}"))?;
    let ncoh_pte = mmu::encode_pte(
        mmu::Architecture::VoltaIntegrated,
        mmu::Pte {
            address: 0x1_0000_0000,
            aperture: mmu::Aperture::SystemNonCoherent,
            protection: mmu::Protection::ReadWrite,
            cached: false,
            access_counters_disabled: false,
        },
        mmu::K4,
    )
    .map_err(|e| format!("VoltaIntegrated non-coherent encode_pte failed: {e:?}"))?;
    if coh_pte == 0 || ncoh_pte == 0 || coh_pte == ncoh_pte || gv11b_fw::GV11B_POLICY.compute_cap != (7, 2) {
        return Err("VoltaIntegrated sysmem PTE or GV11B_POLICY check failed".to_string());
    }

    println!(
        "PASS  Gate 1: GV11B 0x{chip_id:x} matches nv_rs_core::gpu::chip_arch + VoltaIntegrated MMU ({}, non-GSP, sm_72)",
        t194.name
    );
    Ok(chars)
}

fn run_gate2() -> Result<(), String> {
    let expected = [('A', 31u32), ('B', 31u32), ('C', 31u32), ('D', 34u32)];
    let mut counts = [0u32; 4];
    for (idx, &(letter, exp_regions)) in expected.iter().enumerate() {
        let path = format!("/usr/lib/firmware/gv11b/NET{letter}_img.bin");
        let bytes = fs::read(&path).map_err(|e| format!("read({path}) failed: {e}"))?;
        let netlist = gv11b_fw::parse_netlist(&bytes)
            .map_err(|e| format!("gv11b_fw::parse_netlist({path}) failed: {e:?}"))?;
        let count = netlist.region_count();
        counts[idx] = count;
        if count != exp_regions {
            return Err(format!(
                "{path}: region_count={count}, expected {exp_regions}"
            ));
        }
        println!(
            "        NET{letter}_img.bin: {} bytes, header_word0=0x{:08x}, regions={count}",
            bytes.len(),
            netlist.header_word0()
        );
    }

    let acr_bytes = fs::read("/usr/lib/firmware/gv11b/acr_ucode_prod.bin")
        .map_err(|e| format!("read(acr_ucode_prod.bin) failed: {e}"))?;
    let acr = gv11b_fw::parse_acr_header(&acr_bytes)
        .map_err(|e| format!("parse_acr_header(acr_ucode_prod.bin) failed: {e:?}"))?;
    let fecs_bytes = fs::read("/usr/lib/firmware/gv11b/fecs.bin")
        .map_err(|e| format!("read(fecs.bin) failed: {e}"))?;
    let fecs = gv11b_fw::parse_falcon_desc(&fecs_bytes)
        .map_err(|e| format!("parse_falcon_desc(fecs.bin) failed: {e:?}"))?;
    let gpccs_bytes = fs::read("/usr/lib/firmware/gv11b/gpccs.bin")
        .map_err(|e| format!("read(gpccs.bin) failed: {e}"))?;
    let gpccs = gv11b_fw::parse_falcon_desc(&gpccs_bytes)
        .map_err(|e| format!("parse_falcon_desc(gpccs.bin) failed: {e:?}"))?;
    let pmu_bytes = fs::read("/usr/lib/firmware/gv11b/gpmu_ucode_desc.bin")
        .map_err(|e| format!("read(gpmu_ucode_desc.bin) failed: {e}"))?;
    let pmu = gv11b_fw::parse_pmu_desc(&pmu_bytes)
        .map_err(|e| format!("parse_pmu_desc(gpmu_ucode_desc.bin) failed: {e:?}"))?;
    println!(
        "        acr_ucode_prod.bin: magic=0x{:x} data={} B; fecs size={} B; gpccs size={} B; gpmu app={} B",
        acr.magic, acr.data_size, fecs.size, gpccs.size, pmu.app_size
    );

    println!(
        "PASS  Gate 2: gv11b_fw verified NET{{A..D}}_img.bin {:?} + acr/fecs/gpccs/gpmu descriptors",
        counts
    );
    Ok(())
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum SubmitMode {
    Auto,
    Usermode,
    Ioctl,
}

fn open_tsg(ctrl_fd: i32) -> Result<i32, String> {
    let mut args = NvgpuGpuOpenTsgArgs::default();
    match xioctl(ctrl_fd, NVGPU_GPU_IOCTL_OPEN_TSG, &mut args) {
        Ok(()) => Ok(args.tsg_fd as i32),
        Err(ENOTTY) => {
            let mut r35 = NvgpuGpuOpenTsgArgsR35::default();
            xioctl(ctrl_fd, NVGPU_GPU_IOCTL_OPEN_TSG_R35, &mut r35)
                .map_err(|e| format!("OPEN_TSG(R35) failed: errno={e}"))?;
            Ok(r35.tsg_fd as i32)
        }
        Err(e) => Err(format!("OPEN_TSG failed: errno={e}")),
    }
}

fn setup_bind_channel(
    channel_fd: i32,
    userd_fd: i32,
    gpfifo_fd: i32,
    num_entries: u32,
    usermode: bool,
) -> Result<u32, String> {
    let flags = if usermode {
        NVGPU_CHANNEL_SETUP_BIND_FLAGS_DETERMINISTIC | NVGPU_CHANNEL_SETUP_BIND_FLAGS_USERMODE_SUPPORT
    } else {
        0
    };
    let mut args = NvgpuChannelSetupBindArgs {
        num_gpfifo_entries: num_entries,
        num_inflight_jobs: 0,
        flags,
        userd_dmabuf_fd: if usermode { userd_fd } else { 0 },
        gpfifo_dmabuf_fd: gpfifo_fd,
        ..Default::default()
    };
    match xioctl(channel_fd, NVGPU_IOCTL_CHANNEL_SETUP_BIND, &mut args) {
        Ok(()) => {
            println!(
                "        SETUP_BIND(R36, usermode={usermode}): token=0x{:x} gpfifo_va=0x{:x} userd_va=0x{:x} mmio_va=0x{:x}",
                args.work_submit_token,
                args.gpfifo_gpu_va,
                args.userd_gpu_va,
                args.usermode_mmio_gpu_va
            );
            Ok(args.work_submit_token)
        }
        Err(ENOTTY) => {
            let mut r35 = NvgpuChannelSetupBindArgsR35 {
                num_gpfifo_entries: num_entries,
                num_inflight_jobs: 0,
                flags,
                userd_dmabuf_fd: if usermode { userd_fd } else { 0 },
                gpfifo_dmabuf_fd: gpfifo_fd,
                ..Default::default()
            };
            xioctl(channel_fd, NVGPU_IOCTL_CHANNEL_SETUP_BIND_R35, &mut r35)
                .map_err(|e| format!("SETUP_BIND(R35) failed: errno={e}"))?;
            println!(
                "        SETUP_BIND(R35, usermode={usermode}): token=0x{:x}",
                r35.work_submit_token
            );
            Ok(r35.work_submit_token)
        }
        Err(e) => Err(format!("SETUP_BIND(usermode={usermode}) failed: errno={e}")),
    }
}

struct Gate3State {
    ctrl_fd: i32,
    nvmap_fd: i32,
    as_fd: i32,
    tsg_fd: i32,
    channel_fd: i32,
    doorbell: *mut u8,
    doorbell_len: usize,
    space_reserved: bool,
    bufs: Vec<NvmapBuffer>,
}

impl Drop for Gate3State {
    fn drop(&mut self) {
        if !self.doorbell.is_null() {
            unsafe { munmap(self.doorbell as *mut c_void, self.doorbell_len) };
            self.doorbell = core::ptr::null_mut();
        }
        if self.channel_fd >= 0 {
            unsafe { close(self.channel_fd) };
            self.channel_fd = -1;
        }
        if self.tsg_fd >= 0 {
            unsafe { close(self.tsg_fd) };
            self.tsg_fd = -1;
        }
        for b in self.bufs.iter_mut().rev() {
            b.teardown(self.nvmap_fd, self.as_fd);
        }
        if self.space_reserved && self.as_fd >= 0 {
            let mut fs = NvgpuAsFreeSpaceArgs {
                offset: 0x1_0000_0000,
                pages: 0x1_0000,
                page_size: 4096,
                padding: [0; 3],
            };
            let _ = xioctl(self.as_fd, NVGPU_AS_IOCTL_FREE_SPACE, &mut fs);
        }
        if self.as_fd >= 0 {
            unsafe { close(self.as_fd) };
            self.as_fd = -1;
        }
        if self.nvmap_fd >= 0 {
            unsafe { close(self.nvmap_fd) };
            self.nvmap_fd = -1;
        }
        if self.ctrl_fd >= 0 {
            unsafe { close(self.ctrl_fd) };
            self.ctrl_fd = -1;
        }
    }
}

fn run_gate3(chars: &GpuCharsSummary, mode: SubmitMode) -> Result<(), String> {
    let ctrl_fd = open_dev(NVGPU_DEV_CTRL_PATH, O_RDWR | O_CLOEXEC)?;
    let nvmap_fd = match open_dev(NVMAP_DEV_PATH, O_RDWR | O_SYNC | O_CLOEXEC) {
        Ok(fd) => fd,
        Err(e) => {
            unsafe { close(ctrl_fd) };
            return Err(e);
        }
    };

    let mut state = Gate3State {
        ctrl_fd,
        nvmap_fd,
        as_fd: -1,
        tsg_fd: -1,
        channel_fd: -1,
        doorbell: core::ptr::null_mut(),
        doorbell_len: 0,
        space_reserved: false,
        bufs: Vec::new(),
    };

    // 1. Unified GPU AS [0x4000000, 0x2000000000)
    let mut as_args = NvgpuGpuAllocAsArgs {
        big_page_size: 0,
        as_fd: -1,
        flags: NVGPU_GPU_ALLOC_AS_FLAGS_UNIFIED_VA,
        reserved: 0,
        va_range_start: 0x0400_0000,
        va_range_end: 0x20_0000_0000,
        va_range_split: 0,
        padding: [0; 6],
    };
    xioctl(state.ctrl_fd, NVGPU_GPU_IOCTL_ALLOC_AS, &mut as_args)
        .map_err(|e| format!("ALLOC_AS failed: errno={e}"))?;
    state.as_fd = as_args.as_fd;

    // 2. Reserve fixed AS space at 4 GiB (256 MiB window, < 1<<40, outside [0xfe00_0000, 0x1_0000_0000)).
    let space_base = 0x1_0000_0000u64;
    let mut sp_args = NvgpuAsAllocSpaceArgs {
        pages: 0x1_0000,
        page_size: 4096,
        flags: NVGPU_AS_ALLOC_SPACE_FLAGS_FIXED_OFFSET,
        offset_or_align: space_base,
        padding: [0; 2],
    };
    xioctl(state.as_fd, NVGPU_AS_IOCTL_ALLOC_SPACE, &mut sp_args)
        .map_err(|e| format!("ALLOC_SPACE failed: errno={e}"))?;
    state.space_reserved = true;

    // 3. Determine coherent MAP_BUFFER_EX flags per kernel dialect.
    let r35_dialect = (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_MAP_DIRECT_KIND_CTRL) != 0;
    let io_coherence = (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_IO_COHERENCE) != 0;
    let mut map_flags =
        NVGPU_AS_MAP_FLAGS_FIXED_OFFSET | (NVGPU_AS_MAP_ACCESS_READ_WRITE << NVGPU_AS_MAP_FLAGS_ACCESS_SHIFT);
    if r35_dialect {
        map_flags |= NVGPU_AS_MAP_FLAGS_DIRECT_KIND_CTRL | NVGPU_AS_MAP_FLAGS_IO_COHERENT | NVGPU_AS_MAP_FLAGS_PLATFORM_ATOMIC;
    } else if io_coherence {
        map_flags |= NVGPU_AS_MAP_FLAGS_SYSTEM_COHERENT;
    }

    let wc_flags = NVMAP_HANDLE_WRITE_COMBINE | NVMAP_HANDLE_ZEROED_PAGES;
    let mut dialect: Option<NvmapAllocDialect> = None;

    // Indices in state.bufs:
    // 0: code, 1: constants, 2: output, 3: qmd, 4: completion, 5: pushbuf, 6: gpfifo, 7: userd, 8: err_notifier
    const IDX_CODE: usize = 0;
    const IDX_CONST: usize = 1;
    const IDX_OUTPUT: usize = 2;
    const IDX_QMD: usize = 3;
    const IDX_COMP: usize = 4;
    const IDX_PUSH: usize = 5;
    const IDX_GPFIFO: usize = 6;
    const IDX_USERD: usize = 7;
    const IDX_ERR: usize = 8;

    let gpfifo_entries: u32 = 1024;
    let specs = [
        (4096usize, Some(space_base + 0x0010_0000)), // code
        (4096usize, Some(space_base + 0x0010_1000)), // constants
        (4096usize, Some(space_base + 0x0010_2000)), // output
        (4096usize, Some(space_base + 0x0010_3000)), // qmd
        (4096usize, Some(space_base + 0x0010_4000)), // completion
        (4096usize, Some(space_base + 0x0010_5000)), // pushbuf
        ((gpfifo_entries as usize) * 8, None),       // gpfifo (mapped by SETUP_BIND)
        (4096usize, None),                           // userd (mapped by SETUP_BIND)
        (4096usize, None),                           // error notifier
    ];

    for (sz, maybe_va) in specs {
        let mut buf = NvmapBuffer::alloc(state.nvmap_fd, sz, wc_flags, &mut dialect)?;
        if let Some(va) = maybe_va {
            buf.map_gpu(state.as_fd, map_flags, va)?;
        }
        state.bufs.push(buf);
    }
    println!(
        "        nvmap dialect: {}, map_flags=0x{map_flags:x}",
        dialect.map(|d| d.label()).unwrap_or("unknown")
    );

    let bindings = gv100::Bindings {
        code: state.bufs[IDX_CODE].gpu_va.unwrap(),
        constants: state.bufs[IDX_CONST].gpu_va.unwrap(),
        output: state.bufs[IDX_OUTPUT].gpu_va.unwrap(),
        qmd: state.bufs[IDX_QMD].gpu_va.unwrap(),
        completion: state.bufs[IDX_COMP].gpu_va.unwrap(),
    };
    let validated = bindings
        .validate()
        .map_err(|e| format!("gv100::Bindings::validate failed: {e:?}"))?;

    // 4. Open TSG and channel, bind AS and TSG.
    state.tsg_fd = open_tsg(state.ctrl_fd)?;

    let mut open_ch = NvgpuGpuOpenChannelArgs { runlist_id_or_fd: -1 };
    xioctl(state.ctrl_fd, NVGPU_GPU_IOCTL_OPEN_CHANNEL, &mut open_ch)
        .map_err(|e| format!("OPEN_CHANNEL failed: errno={e}"))?;
    state.channel_fd = open_ch.runlist_id_or_fd;

    let mut bind_as = NvgpuAsBindChannelArgs {
        channel_fd: state.channel_fd as u32,
    };
    xioctl(state.as_fd, NVGPU_AS_IOCTL_BIND_CHANNEL, &mut bind_as)
        .map_err(|e| format!("AS_IOCTL_BIND_CHANNEL failed: errno={e}"))?;

    let mut bind_tsg = NvgpuTsgBindChannelExArgs {
        channel_fd: state.channel_fd,
        subcontext_id: 0,
        reserved: [0; 16],
    };
    xioctl(state.tsg_fd, NVGPU_TSG_IOCTL_BIND_CHANNEL_EX, &mut bind_tsg)
        .map_err(|e| format!("TSG_IOCTL_BIND_CHANNEL_EX failed: errno={e}"))?;

    let mut wdt = NvgpuChannelWdtArgs {
        wdt_status: NVGPU_CHANNEL_DISABLE_WDT,
        timeout_ms: 0,
    };
    let _ = xioctl(state.channel_fd, NVGPU_IOCTL_CHANNEL_WDT, &mut wdt);

    let mut err_not = NvgpuSetErrorNotifierArgs {
        offset: 0,
        size: 4096,
        mem: state.bufs[IDX_ERR].dmabuf_fd as u32,
        padding: 0,
    };
    let _ = xioctl(
        state.channel_fd,
        NVGPU_IOCTL_CHANNEL_SET_ERROR_NOTIFIER,
        &mut err_not,
    );

    // 5. SETUP_BIND: choose usermode submit if supported and requested, else ioctl SUBMIT_GPFIFO.
    let supports_usermode = (chars.flags & NVGPU_GPU_FLAGS_SUPPORT_USERMODE_SUBMIT) != 0;
    let use_usermode = match mode {
        SubmitMode::Auto => supports_usermode,
        SubmitMode::Usermode => {
            if !supports_usermode {
                return Err("USERMODE_SUBMIT not supported by nvgpu characteristics".to_string());
            }
            true
        }
        SubmitMode::Ioctl => false,
    };

    let mut active_usermode = false;
    let mut work_submit_token = 0u32;
    if use_usermode {
        work_submit_token = setup_bind_channel(
            state.channel_fd,
            state.bufs[IDX_USERD].dmabuf_fd,
            state.bufs[IDX_GPFIFO].dmabuf_fd,
            gpfifo_entries,
            true,
        )?;
        // Map usermode doorbell page from ctrl_fd (try 64 KiB, fallback 4 KiB).
        for len in [65536usize, 4096usize] {
            let p = unsafe {
                mmap(
                    core::ptr::null_mut(),
                    len,
                    PROT_READ | PROT_WRITE,
                    MAP_SHARED,
                    state.ctrl_fd,
                    0,
                )
            };
            if p != MAP_FAILED {
                state.doorbell = p as *mut u8;
                state.doorbell_len = len;
                active_usermode = true;
                println!("        doorbell mapped from ctrl_fd ({len} bytes)");
                break;
            }
        }
        if !active_usermode {
            let err = last_errno();
            return Err(format!("mmap(ctrl_fd) for usermode doorbell failed: errno={err}"));
        }
    } else {
        let _ = setup_bind_channel(
            state.channel_fd,
            0,
            state.bufs[IDX_GPFIFO].dmabuf_fd,
            gpfifo_entries,
            false,
        )?;
    }

    // 6. Allocate VOLTA_COMPUTE_A object on channel.
    let mut obj = NvgpuAllocObjCtxArgs {
        class_num: VOLTA_COMPUTE_A,
        flags: 0,
        obj_id: 0,
    };
    xioctl(state.channel_fd, NVGPU_IOCTL_CHANNEL_ALLOC_OBJ_CTX, &mut obj)
        .map_err(|e| format!("ALLOC_OBJ_CTX(0x{VOLTA_COMPUTE_A:04x}) failed: errno={e}"))?;
    println!("        ALLOC_OBJ_CTX(0x{VOLTA_COMPUTE_A:04x}): obj_id=0x{:x}", obj.obj_id);

    // 7. Populate compiled sm70 binary once.
    state.bufs[IDX_CODE].write_bytes(0, gv100::CODE);
    cpu_dsb_sy();

    let push_va = state.bufs[IDX_PUSH].gpu_va.unwrap();
    let push_bytes = (gv100::PUSH_WORDS * 4) as u32;
    let gp_entry = GpEntry::encode(HostFormat::Turing, push_va, push_bytes, false)
        .map_err(|e| format!("GpEntry::encode failed: {e:?}"))?;

    let seeds: [(u32, u32); 3] = [
        (0x12f0_4321, 0x1111_0001),
        (0xdead_beef, 0x2222_0002),
        (0x5a5a_1337, 0x3333_0003),
    ];

    let mut gp_put: u32 = 0;

    for (run_idx, &(seed, payload_raw)) in seeds.iter().enumerate() {
        let payload = NonZeroU32::new(payload_raw).unwrap();

        // Clear output and completion before each dispatch.
        for i in 0..gv100::OUTPUT_WORDS {
            state.bufs[IDX_OUTPUT].write_u32(i * 4, 0xaaaa_aaaa);
        }
        state.bufs[IDX_COMP].write_u32(0, 0);

        let mut const_words = [0u32; gv100::CONSTANT_WORDS];
        gv100::write_constants(&mut const_words, validated, seed);
        state.bufs[IDX_CONST].write_u32_words(0, &const_words);

        let mut qmd_words = [0u32; gv100::QMD_WORDS];
        gv100::write_qmd(&mut qmd_words, validated, payload);
        state.bufs[IDX_QMD].write_u32_words(0, &qmd_words);

        let mut push_words = [0u32; gv100::PUSH_WORDS];
        gv100::write_pushbuffer(&mut push_words, validated, 1)
            .map_err(|e| format!("write_pushbuffer failed: {e:?}"))?;
        state.bufs[IDX_PUSH].write_u32_words(0, &push_words);

        cpu_dsb_sy();

        if active_usermode {
            let slot = (gp_put % gpfifo_entries) as usize;
            state.bufs[IDX_GPFIFO].write_u64(slot * 8, gp_entry.0);
            cpu_dsb_sy();

            gp_put = gp_put.wrapping_add(1);
            // USERD GP_PUT is word 35 (byte offset 0x8c)
            state.bufs[IDX_USERD].write_u32(0x8c, gp_put);
            cpu_dsb_sy();

            // Volta usermode doorbell offset 0x90
            unsafe {
                write_volatile(state.doorbell.add(0x90) as *mut u32, work_submit_token);
            }
            cpu_dsb_sy();
        } else {
            let mut raw_entry = gp_entry.0;
            let mut submit = NvgpuSubmitGpfifoArgs {
                gpfifo: (&mut raw_entry as *mut u64) as u64,
                num_entries: 1,
                flags: NVGPU_SUBMIT_GPFIFO_FLAGS_FENCE_GET,
                fence_out: NvgpuFence::default(),
            };
            xioctl(state.channel_fd, NVGPU_IOCTL_CHANNEL_SUBMIT_GPFIFO, &mut submit)
                .map_err(|e| format!("SUBMIT_GPFIFO failed: errno={e}"))?;
        }

        // Bounded poll up to 2 seconds for completion[0] == payload.
        let deadline = Instant::now() + Duration::from_secs(2);
        let mut observed: u32;
        let mut spins = 0u32;
        loop {
            cpu_dmb_ld();
            observed = state.bufs[IDX_COMP].read_u32(0);
            if observed == payload.get() {
                break;
            }
            if Instant::now() >= deadline {
                let gp_get = if active_usermode {
                    state.bufs[IDX_USERD].read_u32(0x88)
                } else {
                    0
                };
                let err_ts_lo = state.bufs[IDX_ERR].read_u32(0);
                let err_ts_hi = state.bufs[IDX_ERR].read_u32(4);
                let err_info32 = state.bufs[IDX_ERR].read_u32(8);
                let err_status = state.bufs[IDX_ERR].read_u32(12);
                return Err(format!(
                    "run {run_idx} (seed=0x{seed:08x}) timed out after 2s: completion[0]=0x{observed:08x} \
                     (expected 0x{:08x}), gp_get={gp_get}, gp_put={gp_put}, \
                     err_notifier=({err_ts_lo:#x},{err_ts_hi:#x},info={err_info32:#x},status={err_status:#x})",
                    payload.get()
                ));
            }
            spins += 1;
            if spins > 1000 {
                std::thread::sleep(Duration::from_micros(50));
            } else {
                core::hint::spin_loop();
            }
        }

        // Verify all 64 output words.
        for i in 0..gv100::OUTPUT_WORDS {
            let actual = state.bufs[IDX_OUTPUT].read_u32(i * 4);
            let expected = gv100::expected_output(seed, i as u32);
            if actual != expected {
                return Err(format!(
                    "run {run_idx} seed=0x{seed:08x} output[{i}] mismatch: got 0x{actual:08x}, expected 0x{expected:08x}"
                ));
            }
        }
        println!(
            "        run {}: seed=0x{seed:08x} completion=0x{observed:08x} output[0..64] verified ({})",
            run_idx + 1,
            if active_usermode { "usermode" } else { "ioctl" }
        );
    }

    println!(
        "PASS  Gate 3: GV11B hardware compute dispatch verified across {} seeds (zero libcuda)",
        seeds.len()
    );
    Ok(())
}

fn parse_args() -> Result<(bool, bool, bool, SubmitMode), String> {
    let mut g1 = false;
    let mut g2 = false;
    let mut g3 = false;
    let mut mode = SubmitMode::Auto;

    for arg in env::args().skip(1) {
        match arg.as_str() {
            "--gate1" => g1 = true,
            "--gate2" => g2 = true,
            "--gate3" => g3 = true,
            "--usermode" => mode = SubmitMode::Usermode,
            "--submit-ioctl" => mode = SubmitMode::Ioctl,
            "--help" | "-h" => {
                println!("Usage: nvdriver-gv11b-runner [--gate1] [--gate2] [--gate3] [--usermode|--submit-ioctl]");
                std::process::exit(0);
            }
            other => return Err(format!("unknown argument: {other}")),
        }
    }
    if !g1 && !g2 && !g3 {
        g1 = true;
        g2 = true;
        g3 = true;
    }
    Ok((g1, g2, g3, mode))
}

fn main() -> ExitCode {
    let (g1, g2, g3, mode) = match parse_args() {
        Ok(v) => v,
        Err(e) => {
            eprintln!("FAIL: {e}");
            return ExitCode::from(2);
        }
    };

    let chars = if g1 || g3 {
        let ctrl_fd = match open_dev(NVGPU_DEV_CTRL_PATH, O_RDWR | O_CLOEXEC) {
            Ok(fd) => fd,
            Err(e) => {
                eprintln!("FAIL Gate 1: {e}");
                return ExitCode::from(1);
            }
        };
        let res = run_gate1(ctrl_fd);
        unsafe { close(ctrl_fd) };
        match res {
            Ok(c) => Some(c),
            Err(e) => {
                eprintln!("FAIL Gate 1: {e}");
                return ExitCode::from(1);
            }
        }
    } else {
        None
    };

    if g2 {
        if let Err(e) = run_gate2() {
            eprintln!("FAIL Gate 2: {e}");
            return ExitCode::from(1);
        }
    }

    if g3 {
        let c = chars.expect("characteristics loaded for gate 3");
        if let Err(e) = run_gate3(&c, mode) {
            eprintln!("FAIL Gate 3: {e}");
            return ExitCode::from(1);
        }
    }

    println!("RESULT PASS: all requested GV11B bridge gates succeeded");
    ExitCode::SUCCESS
}
