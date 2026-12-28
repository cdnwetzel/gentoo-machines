# VMware ESXi 6.7 Guest (vmware-esxi67) - Hardware Reference

**Current OS**: Gentoo Linux, installed 2026-12-22 and verified 2026-12-23 (see `STATUS.md`).
This is the fleet's first virtual machine. Everything below is the *virtual* hardware ESXi
presents to the guest, harvested from the running Gentoo install
(`harvest/*_2026-12-23.log`). The physical host is out of scope.

## System Overview

| Field | Value |
|-------|-------|
| **Hypervisor** | VMware ESXi 6.7 |
| **DMI product** | `VMware7,1` (sys_vendor `VMware, Inc.`) |
| **Virtual board** | 440BX Desktop Reference Platform (PIIX4 chipset) |
| **Firmware** | VMware EFI `VMW71.00V.16707776.B64.2008070230` (2020-08-07) |
| **Chassis** | type 1 (Other) |
| **Host CPU** | Intel Xeon Gold 6240 @ 2.60GHz (Cascade Lake-SP, family 6 model 85 stepping 7) |
| **vCPUs** | 8, presented as **8 sockets × 1 core × 1 thread** |
| **NUMA** | 1 node |
| **RAM** | 32GB (2× 16GB virtual DIMMs `VMW-16384MB`), non-ECC as presented |
| **Boot** | UEFI 64-bit, **Secure Boot disabled** |
| **Suspend** | s2idle only (no S3); irrelevant — ESXi owns power state, guest is always-on |
| **Compiler flags** | `-march=skylake-avx512 -O2 -pipe` (**not** `cascadelake` — see CPU Features) |

## CPU Features

The guest does **not** see everything the host CPU has. `/proc/cpuinfo` on the guest:

```
fpu vme de pse tsc msr pae mce cx8 apic sep mtrr pge mca cmov pat pse36 clflush mmx fxsr sse sse2
ss syscall nx pdpe1gb rdtscp lm constant_tsc arch_perfmon nopl xtopology tsc_reliable nonstop_tsc
cpuid tsc_known_freq pni pclmulqdq ssse3 fma cx16 pcid sse4_1 sse4_2 x2apic movbe popcnt
tsc_deadline_timer aes xsave avx f16c rdrand hypervisor lahf_lm abm 3dnowprefetch cpuid_fault ssbd
ibrs ibpb stibp ibrs_enhanced fsgsbase tsc_adjust bmi1 avx2 smep bmi2 invpcid avx512f avx512dq
rdseed adx smap clflushopt clwb avx512cd avx512bw avx512vl xsaveopt xsavec xsaves arat pku ospke
md_clear flush_l1d arch_capabilities
```

- **AVX-512 present**: F, DQ, CD, BW, VL — the Skylake-SP set.
- **AVX-512 VNNI absent**. A Cascade Lake CPU has it; ESXi does not pass it to this guest
  (EVC baseline or VM hardware version — not checked from inside the guest).
- **No `vmx`**: nested virtualization is not exposed, so KVM inside the guest is useless.
- **No cpufreq / MWAIT**: frequency and C-states belong to the host.
- `gcc -march=native` resolves to **`skylake-avx512`**. `-march=cascadelake` additionally turns
  on `-mavx512vnni`, which can produce SIGILL here. The first build used `cascadelake`; see
  `STATUS.md` for the rebuild.

CPU_FLAGS_X86 (`cpuid2cpuflags`, 2026-12-23):
`aes avx avx2 avx512bw avx512cd avx512dq avx512f avx512vl bmi1 bmi2 f16c fma3 mmx mmxext pclmul popcnt rdrand sse sse2 sse3 sse4_1 sse4_2 ssse3`

Microcode: `0x5003103`, owned by the host. A guest cannot load microcode, so the
`intel-microcode` package and `/boot/amd-uc.img` do nothing here.

## PCI Devices

All devices carry VMware subsystem IDs (`15ad:xxxx`).

| BDF | Device | PCI ID | Driver | Built-in? |
|-----|--------|--------|--------|-----------|
| 00:00.0 | 440BX Host bridge | `[8086:7190]` | agpgart-intel | yes |
| 00:01.0 | 440BX AGP bridge | `[8086:7191]` | - | - |
| 00:07.0 | PIIX4 ISA bridge | `[8086:7110]` | - | - |
| 00:07.1 | PIIX4 IDE (virtual CD-ROM) | `[8086:7111]` | ata_piix | yes |
| 00:07.3 | PIIX4 ACPI | `[8086:7113]` | - | - |
| 00:07.7 | VMware VMCI | `[15ad:0740]` | vmw_vmci | yes |
| 00:0f.0 | VMware SVGA II | `[15ad:0405]` | vmwgfx | yes |
| 00:11.0 | VMware PCI bridge | `[15ad:0790]` | - | - |
| 00:15.0–00:18.7 | 32× VMware PCIe Root Port | `[15ad:07a0]` | pcieport | yes |
| 03:00.0 | VMware PVSCSI | `[15ad:07c0]` | vmw_pvscsi | yes (root disk path) |
| 0b:00.0 | VMware VMXNET3 | `[15ad:07b0]` | vmxnet3 | yes |

Every guest driver is built in (`=y`): there is no initramfs, and PVSCSI is on the root-disk path.
`lsmod` shows only four modules (`fuse` and three crypto helpers).

The 32 root ports exhaust the 16-bit I/O space, so the kernel logs
`bridge window [io size 0x1000]: failed to assign` for the last ~19 of them at every boot.
Nothing sits behind those ports, so it's harmless. `update-system.sh verify` filters it.

## Networking

- **NIC**: VMware VMXNET3 (`vmxnet3`), interface **`ens192`**
- **Config**: NetworkManager, DHCP on the office LAN
- **WiFi / Bluetooth**: none presented (kernel has `CFG80211` and `BT` off)

## Storage

- **Controller**: VMware PVSCSI (`vmw_pvscsi`, built-in)
- **Disk**: `sda`, 256GB virtual disk (the kernel logs `Assuming drive cache: write through`, which is normal for a virtual disk)

| Partition | Size | FS | Mount |
|-----------|------|----|-------|
| sda1 | 600M | vfat | /boot/efi |
| sda2 | 2G | ext4 | /boot |
| sda3 | 253.4G | ext4 | / |

- **Optical**: `sr0` on PIIX4 IDE. It still has the Fedora 45 live ISO attached; disconnect it in ESXi.
- **Swap**: zram only (8GB zstd); no swap partition
- **Portage tmpfs**: 8GB at `/var/tmp/portage`. Large packages fall back to `/var/tmp/portage-disk`.
  The harvest suggests 23G for 32GB RAM, but 8G is deliberate because this guest shares the host.

## Graphics

- **VMware SVGA II** via `vmwgfx` (DRM/KMS, built-in). One card, one render node.
- `VIDEO_CARDS="vmware"`: Mesa's svga Gallium driver provides GL.
- open-vm-tools is built with `-resolutionkms`. That USE flag would force Mesa/libdrm
  `-video_cards_vmware` and lose svga GL; vmwgfx KMS plus xrandr handle console resizing.

## Input

- **Keyboard**: AT Translated Set 2 (PS/2)
- **Mouse**: `ImPS/2 Generic Wheel Mouse` (relative PS/2). There is **no USB controller and no USB tablet**,
  and the running kernel has `MOUSE_PS2_VMMOUSE` off. In the ESXi console the pointer is
  relative and can drift from the host cursor. RDP is unaffected. `kernel_config.sh` enables
  `MOUSE_PS2_VMMOUSE` for the next kernel build.

## Audio

None presented by the VM. The PipeWire stack is installed only for fleet consistency.

## VMware Guest Integration

| Component | State |
|-----------|-------|
| open-vm-tools | 13.1.0 (`~amd64`), service `vmware-tools` in default runlevel, `vmtoolsd` running |
| `-vgauth` | vSphere SSO guest auth dropped: xmlsec1 1.3.9+ removed an API vgauth still calls |
| VMware timesync | **Disabled**: chrony keeps the clock (stratum 3). Don't enable both. |
| VMCI | built-in |
| vsock | off in the running kernel; `kernel_config.sh` enables `VSOCKETS` + `VMWARE_VMCI_VSOCKETS` |
| Balloon | `VMWARE_BALLOON=y` |
| PTP (`ptp_vmw`) | off (chrony is enough) |

## Remote Access

| Service | Port | Notes |
|---------|------|-------|
| sshd | 22 | pubkey + keyboard-interactive; `PasswordAuthentication no` |
| xrdp + xorgxrdp | 3389 | from the **GURU** overlay (dropped from ::gentoo); sessions start XFCE via `~/.xsession` |
| LightDM | console | XFCE session on the ESXi console |

No host firewall, which is the same as the rest of the fleet apart from the XPS 9510's Ollama port.

## Software Environment

- **Profile**: `default/linux/amd64/23.0/desktop`, OpenRC + elogind
- **Kernel**: 6.18.70-gentoo (gentoo-sources 6.18 LTS track)
- **Toolchain**: GCC 16.2.1, glibc 2.43, binutils 2.47, Python 3.13 + 3.14
- **Desktop**: XFCE 4.20 + LightDM; Google Chrome and Microsoft Edge (prebuilt); VS Code, Geany
- **Repos**: `gentoo` (rsync) + `guru` (git, xrdp only)
- **Packages**: 957 installed after the 2026-12-28 workload additions; world matches `world` in this directory
- **Workload stack (2026-12-28)**: WebKitGTK 4.1 (Tauri 2), Rust 1.99 (`rust-bin`), PowerShell 7.6, cifs-utils, MSSQL ODBC Driver 18 in `/opt/microsoft`, unixODBC, Tesseract 5.5 + poppler + Ghostscript + ocrmypdf 17.1 (venv in `/opt`); see STATUS.md Workloads
