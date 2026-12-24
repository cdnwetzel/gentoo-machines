# Dell Precision 7920 Tower — Hardware Reference

> **2026-12-24: the 7920 had a hardware failure and was returned.** The root disk and A4500s
> are back in the Precision T5810 (`machines/precision-t5810/`). Kept as staging in case a
> replacement arrives.

**Status: PRE-HARVEST.** Created 2026-12-16 while the machine was out for warranty
repair or replacement (memory slot failure). Nothing here comes from `tools/harvest.sh`.
The configs in this directory are the T5810's, changed only where the move to this
chassis would otherwise break. Replace this file with real harvest output when the
machine is back.

This is not the Precision 7960 (`machines/precision-7960/`, RHEL, reference only).

## What is known

| Item | Value | Source |
|------|-------|--------|
| CPU | 2x Xeon Gold 6152, 22C/44T each, 2.1 GHz base (Skylake-SP, AVX-512, no VNNI) | owner |
| Topology | 44C/88T, 2 NUMA nodes, 6 memory channels per socket | CPU spec |
| RAM | 384GB DDR4 ECC (the T5810's 8x32GB plus this box's own 128GB) | owner |
| GPU | 2x RTX A4500 + 4-link NVLink bridge, moved from the T5810 | owner |
| Root disk | Samsung 990 PRO 2TB NVMe, moved from the T5810, has already booted here | owner |
| CPU signature | `0x00050654` (family 6, model 85, stepping 4) | CPU spec |
| `-march` | `skylake-avx512` (staged, see below) | GCC |

## Expected, to confirm by harvest

- **Ethernet**: Intel I219-LM (`e1000e`) plus Intel I210 (`igb`). Both are built as
  modules. The interface will not be `enp0s25` as on the T5810.
- **EDAC**: `skx_edac`, which reports corrected errors per DIMM.
- **Chipset**: C621 (Lewisburg).
- **NVMe behind VMD**: possible if VMD is enabled in BIOS. `VMD=y` is set so the
  root disk is reachable either way.
- **GPU and NVMe NUMA node**: unknown. The x16 slots are split between the two CPUs.
  Check `cat /sys/bus/pci/devices/*/numa_node` and put both A4500s on one socket if
  the NVLink bridge spacing allows.
- **CPU numbering**: unknown. Read `lscpu -e` before writing any `nohz_full`,
  `isolcpus` or `numactl` core list. The lists in
  `machines/precision-t5810/vllm/kernel/cmdline.txt` are T5810-only.

## What differs from precision-t5810

| File | Change |
|------|--------|
| `kernel_config.sh` | `NR_CPUS` 44 → 88; adds `EDAC_SKX`, `MEMORY_FAILURE`, `IGB`, `VMD`, `INTEL_UNCORE_FREQ_CONTROL`; `X86_NATIVE_CPU` off |
| `make.conf` | Microcode for both CPU signatures; `-j88 -l88`; `-march` and `CPU_FLAGS_X86` left at Broadwell on purpose |
| `zram-init.conf` | `maxs0` 22 → 44 |
| `sysctl-performance.conf` | Comments only |
| `package.use`, `package.accept_keywords`, `world` | Headers only |

`EDAC_SBRIDGE` and `E1000E` stay, so one kernel boots both machines.

The live T5810 was already ahead of the repo on 2026-12-16: its running 6.18.47 kernel
has `NR_CPUS=128`, `EDAC_SKX=m`, `IGB=m` and `VMD=y`, and its `/etc/portage/make.conf`
already carries both microcode signatures. So the SSD as it stands should bring up all
88 threads here. `MEMORY_FAILURE` and `INTEL_UNCORE_FREQ_CONTROL` are not in that kernel.

## Migration sequence

Parked 2026-12-16 until the 7920 is back from warranty work.

### Before the SSD leaves the T5810
- Confirm Skylake microcode is on disk: `ls /lib/firmware/intel-ucode/06-55-04`
- Rebuild the kernel from `machines/precision-7920/kernel_config.sh` and boot it on the T5810 once
  - Adds `MEMORY_FAILURE` and uncore frequency control; still boots both machines
  - Optional: today's 6.18.47 kernel already handles 88 threads, `skx_edac` and `igb`
- Record a baseline while still on Broadwell: vLLM tokens/sec, `ce_count` on both controllers
- Note where `enp0s25` is hardcoded (NetworkManager profiles, firewall, service configs)
- Commit the staged repo changes so the 7920 can pull them
- Do NOT touch `-march`, `CPU_FLAGS_X86` or `X86_NATIVE_CPU` yet

### Swap day
- Move the NVMe, both A4500s with the NVLink bridge, and the eight DIMMs
- Put both GPUs on slots wired to the same CPU if the bridge spacing allows
- BIOS: performance profile, check whether VMD is on (kernel handles either)

### First boot in the 7920
- Fix the NIC name wherever it was hardcoded
- Rename the host to `precision-7920`; until then pass `--machine precision-7920` to the tools
- Verify: `nproc` is 88, two NUMA nodes, `skx_edac` loaded, 12 DIMMs, `nvidia-smi topo -m` shows NV4
- Run `harvest.sh` and `deep_harvest.sh`; replace the PRE-HARVEST guesses in the repo
- Deploy the 7920 `make.conf` (`-j88`) and `zram-init.conf` (44 streams)

### First two weeks
- Watch `ce_count` per DIMM: errors follow a stick, or they stayed with the T5810
- Read `lscpu -e` and the GPUs' `numa_node`, then redo vLLM pinning for two sockets
- Measure, one change at a time: `max_cstate=1` on vs off, `preempt=none`, uncore min = max
- Decide on `mitigations=off` (your call; Nessus and LAN services run here)
- Try socket 1 for CPU-only work: embed, rerank or a small llama.cpp model under `numactl`

### Only after the T5810 is retired as fallback
- Switch to `-march=skylake-avx512`, refresh `CPU_FLAGS_X86`, `emerge -e @world`
- Drop the Broadwell microcode signature, `EDAC_SBRIDGE`, and consider `X86_NATIVE_CPU`
- Move `headroom-*` and `vllm/` into `machines/precision-7920/`; mark the T5810 retired in the repo

### Open question
- Is the T5810 kept as a fallback for a while, or sold right after the swap? That sets how long the last section waits.

## Not carried over

The install scripts are not copied, because this machine is not installed from
scratch. The service files (`headroom-*`, `vllm/`) stay in `machines/precision-t5810/`
until the move happens; the vLLM core pinning in there needs redoing for two sockets.
