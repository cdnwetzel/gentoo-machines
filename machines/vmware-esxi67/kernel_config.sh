#!/bin/bash
# ============================================================================
# Gentoo Kernel Config - vmware-esxi67 (VMware ESXi 6.7 guest)
# ============================================================================
# Derived from machines/optiplex-3080/kernel_config.sh
# Date: 2026-12-22
#
# CPU: 8x Intel Xeon Gold 6240 vCPU (host Cascade Lake-SP; guest sees
#      Skylake-SP features — AVX-512 without VNNI)
# GPU: VMware SVGA II [15ad:0405] (vmwgfx)
# WiFi: none
# Audio: none (no sound device presented by the VM)
# Storage: VMware PVSCSI (/dev/sda)
# NIC: VMware VMXNET3
# Platform: generic VMware (DMI: VMware7,1)
#
# USAGE:
#   cd /usr/src/linux
#   make defconfig
#   bash /path/to/kernel_config.sh
#   make olddefconfig
#   make -j9 && make modules_install && make install
#
# BOOT STRATEGY: No initramfs — all root-path drivers built-in (=y)
# Verified against the running 6.18.70 build 2026-12-23 (see STATUS.md).
# Edits made after that build (apply at the next kernel update):
#   X86_NATIVE_CPU off, VMware absolute mouse + vsock on, physical-host
#   thermal/KVM and the r8169 leftover from the 3080 base removed.
# ============================================================================

set -euo pipefail

SC="./scripts/config"

if [[ ! -x "$SC" ]]; then
    echo "ERROR: Run this from /usr/src/linux (scripts/config not found)"
    exit 1
fi

echo "=== Applying vmware-esxi67 kernel config ==="
echo ""

# ==========================================================================
# PHASE 1: GENERAL / GENTOO
# ==========================================================================
echo "[Phase 1] General settings..."

$SC --enable IKCONFIG
$SC --enable IKCONFIG_PROC
$SC --set-str DEFAULT_HOSTNAME "vmware-esxi67"

$SC --enable GENTOO_LINUX
$SC --enable GENTOO_LINUX_INIT_SCRIPT
$SC --enable GENTOO_LINUX_PORTAGE
$SC --enable GENTOO_LINUX_UDEV

echo "  [OK] General"

# ==========================================================================
# PHASE 2: PROCESSOR - Intel Xeon Gold 6240 (Cascade Lake-SP)
# ==========================================================================
echo "[Phase 2] Processor configuration..."

$SC --enable SMP
$SC --set-val NR_CPUS 8
# X86_NATIVE_CPU off: -march=native bakes in whatever host the build ran on,
# and a VM can be moved to another ESXi host (or its kernel built elsewhere).
# Generic x86-64 costs nothing measurable for a kernel. Same policy as the
# precision-7920. The 2026-12-22 build had it on.
$SC --disable X86_NATIVE_CPU


$SC --enable SCHED_MC
$SC --enable SCHED_SMT
$SC --enable SCHED_AUTOGROUP
$SC --enable X86_INTEL_PSTATE
$SC --enable CPU_FREQ_GOV_PERFORMANCE
$SC --enable CPU_FREQ_GOV_POWERSAVE
$SC --enable CPU_FREQ_GOV_SCHEDUTIL
$SC --enable CPU_FREQ_DEFAULT_GOV_PERFORMANCE
$SC --enable INTEL_IDLE
$SC --enable MICROCODE
$SC --enable X86_X2APIC

# No physical thermal/power interfaces in a guest: RAPL, PCH thermal, DPTF
# and powerclamp have nothing to bind to (dmesg: "intel_powerclamp: CPU does
# not support MWAIT"). KVM is useless too — ESXi does not expose VMX to this
# guest (no vmx flag; lscpu "VMX unsupported"). All inherited from the 3080.
$SC --disable INTEL_POWERCLAMP
$SC --disable ACPI_DPTF
$SC --disable INT340X_THERMAL
$SC --disable INTEL_PCH_THERMAL
$SC --disable KVM

echo "  [OK] Processor"

# ==========================================================================
# PHASE 3: PERFORMANCE TUNING
# ==========================================================================
echo "[Phase 3] Performance tuning..."

$SC --enable PREEMPT
$SC --enable PREEMPT_DYNAMIC
$SC --enable HZ_1000
$SC --enable NO_HZ_IDLE

# Transparent Huge Pages
$SC --enable TRANSPARENT_HUGEPAGE
$SC --enable TRANSPARENT_HUGEPAGE_ALWAYS

# MGLRU (Multi-Gen LRU)
$SC --enable LRU_GEN
$SC --enable LRU_GEN_ENABLED

# KSM (Kernel Same-page Merging)
$SC --enable KSM

echo "  [OK] Performance"

# ==========================================================================
# PHASE 4: MEMORY / SWAP - zram
# ==========================================================================
echo "[Phase 4] Memory and zram..."

$SC --enable ZRAM
$SC --enable ZRAM_BACKEND_ZSTD
$SC --enable CRYPTO_ZSTD
$SC --enable ZSTD_COMPRESS
$SC --enable ZSTD_DECOMPRESS
$SC --set-str ZRAM_DEF_COMP "zstd"

$SC --enable SWAP
$SC --enable ZSWAP

$SC --enable LZ4_COMPRESS
$SC --enable LZ4HC_COMPRESS

echo "  [OK] Memory"

# ==========================================================================
# PHASE 5: STORAGE
# ==========================================================================
echo "[Phase 5] Storage..."

# VMware PVSCSI MUST be =y (built-in) — boot controller, no initramfs
$SC --enable SCSI
$SC --enable BLK_DEV_SD
$SC --enable SCSI_LOWLEVEL
$SC --enable VMWARE_PVSCSI

# NVMe =y (covers vNVMe disk type if the VM is ever reconfigured)
$SC --enable BLK_DEV_NVME
$SC --enable NVME_CORE

# SATA AHCI — module (covers LSI/SATA virtual disk types)
$SC --enable ATA
$SC --module SATA_AHCI

# I/O scheduler
$SC --enable BLK_DEV_THROTTLING
$SC --enable IOSCHED_BFQ
$SC --enable BFQ_GROUP_IOSCHED

# USB storage
$SC --module USB_STORAGE
$SC --module USB_UAS

# Optical drive (DVD-ROM)
$SC --enable BLK_DEV_SR
$SC --enable ISO9660_FS
$SC --enable UDF_FS

echo "  [OK] Storage"

# ==========================================================================
# PHASE 6: FILESYSTEMS
# ==========================================================================
echo "[Phase 6] Filesystems..."

# Root filesystem must be built-in (no initramfs)
$SC --enable EXT4_FS

# EFI partition must be built-in
$SC --enable VFAT_FS
$SC --enable NLS_CODEPAGE_437
$SC --enable NLS_ISO8859_1
$SC --enable FAT_FS
$SC --enable MSDOS_FS

# Other filesystems as modules
$SC --module BTRFS_FS
$SC --module XFS_FS
$SC --module EXFAT_FS
$SC --module FUSE_FS

# SMB/CIFS client for Windows file shares (2026-12-29). Options mirror the RHEL kernel the
# shares were first mounted from; DFS_UPCALL resolves the share's DFS links (key.dns_resolver
# from keyutils). Added to the running 6.18.70 as modules without a reboot (INSTALL_GOTCHAS #11).
$SC --module CIFS
$SC --enable CIFS_ALLOW_INSECURE_LEGACY
$SC --enable CIFS_UPCALL
$SC --enable CIFS_XATTR
$SC --enable CIFS_POSIX
$SC --enable CIFS_DEBUG
$SC --enable CIFS_DFS_UPCALL
$SC --disable CIFS_SWN_UPCALL
$SC --disable SMB_SERVER

$SC --enable TMPFS
$SC --enable PROC_FS
$SC --enable SYSFS

# EFI variables
$SC --enable EFI_PARTITION
$SC --enable EFIVAR_FS

echo "  [OK] Filesystems"

# ==========================================================================
# PHASE 7: GPU
# ==========================================================================
echo "[Phase 7] GPU..."

$SC --enable DRM

# VMware SVGA II MUST be =y (built-in) — console on vmwgfx, no initramfs
$SC --enable DRM_VMWGFX

# No Intel GPU in the VM
$SC --disable DRM_I915

# Framebuffer
$SC --enable FB
$SC --enable FB_EFI
$SC --enable FRAMEBUFFER_CONSOLE
$SC --enable DRM_FBDEV_EMULATION

echo "  [OK] GPU"


# ==========================================================================
# PHASE 8: AUDIO
# ==========================================================================
echo "[Phase 8] Audio..."

$SC --enable SOUND
$SC --module SND
$SC --module SND_PCM
$SC --module SND_HWDEP
$SC --module SND_SEQ
$SC --module SND_TIMER
$SC --module SND_HRTIMER

# No audio device presented by the VM — keep plain HDA as modules only
# (covers the optional VMware HD Audio device if ever added)
$SC --module SND_HDA_INTEL
$SC --module SND_HDA_CODEC_HDMI
$SC --module SND_HDA_CODEC_REALTEK

# SOF stack not needed in a VM
$SC --disable SND_SOC_SOF_TOPLEVEL 2>/dev/null || true
$SC --disable SND_SOC_SOF_INTEL_TOPLEVEL 2>/dev/null || true
$SC --disable SND_SOC_SOF_PCI 2>/dev/null || true

echo "  [OK] Audio"

# ==========================================================================
# PHASE 9: WIFI — no WiFi hardware detected
# ==========================================================================
echo "[Phase 9] No WiFi hardware — disabling wireless..."

$SC --disable CFG80211
$SC --disable MAC80211
$SC --disable IWLWIFI
$SC --disable BRCMFMAC
$SC --disable MWIFIEX

echo "  [OK] WiFi disabled"

# ==========================================================================
# PHASE 10: BLUETOOTH
# ==========================================================================
echo "[Phase 10] No Bluetooth hardware — disabling..."

$SC --disable BT
$SC --disable BT_RFCOMM
$SC --disable BT_BNEP
$SC --disable BT_HIDP
$SC --disable BT_HCIBTUSB

echo "  [OK] Bluetooth disabled"

# ==========================================================================
# PHASE 12: PLATFORM-SPECIFIC
# ==========================================================================
echo "[Phase 12] Platform drivers..."

# VMware platform — no vendor WMI/SMBIOS hotkeys
$SC --disable X86_PLATFORM_DRIVERS_DELL
$SC --disable DELL_WMI
$SC --disable DELL_SMBIOS

echo "  [OK] Platform"

# ==========================================================================
# PHASE 16: USB / HID
# ==========================================================================
echo "[Phase 16] USB and HID..."

$SC --enable USB
$SC --enable USB_XHCI_HCD
$SC --enable USB_XHCI_PCI
$SC --enable USB_EHCI_HCD
$SC --enable USB_EHCI_PCI

$SC --enable HID
$SC --enable USB_HID
$SC --module HID_MULTITOUCH
$SC --enable INPUT_MOUSEDEV
$SC --enable INPUT_EVDEV
# VMware absolute pointer over PS/2 (the VM has no USB tablet; harvest shows
# only "ImPS/2 Generic Wheel Mouse"). Without it the ESXi console pointer is
# relative and drifts from the host cursor. RDP sessions are unaffected.
$SC --enable INPUT_MOUSE
$SC --enable MOUSE_PS2
$SC --enable MOUSE_PS2_VMMOUSE
$SC --enable INPUT_UINPUT

echo "  [OK] USB/HID"

# ==========================================================================
# PHASE 17: USB ETHERNET
# ==========================================================================
echo "[Phase 17] USB Ethernet..."

# r8169 came from the 3080 base. An explicit disable, not just a removed line:
# update-system.sh builds same-series kernels from the old .config, so a
# dropped --module would leave it =m forever.
$SC --disable R8169
# USB Ethernet (for USB-C hubs/dongles)
$SC --module USB_RTL8152
$SC --module USB_NET_CDCETHER
$SC --module USB_NET_AX88179_178A

echo "  [OK] Ethernet"

# ==========================================================================
# PHASE 18: I2C / SERIAL IO
# ==========================================================================
echo "[Phase 18] I2C and Serial IO..."

$SC --module I2C_I801

# Older chipset (C610/X99) — I2C via i801 SMBus only, no LPSS/Pinctrl

echo "  [OK] I2C"

# ==========================================================================
# PHASE 19: ACPI / POWER
# ==========================================================================
echo "[Phase 19] ACPI platform..."

$SC --enable PCI
$SC --enable PCIEPORTBUS
$SC --enable ACPI
$SC --enable ACPI_BUTTON
$SC --enable ACPI_FAN
$SC --enable ACPI_PROCESSOR
$SC --enable ACPI_THERMAL
$SC --enable ACPI_VIDEO

$SC --module ACPI_WMI

# Desktop/Tower: no battery or laptop backlight
$SC --disable ACPI_AC
$SC --disable ACPI_BATTERY

# No Intel MEI or iTCO watchdog in a virtual machine
$SC --disable INTEL_MEI
$SC --disable INTEL_MEI_ME
$SC --disable INTEL_MEI_HDCP
$SC --disable INTEL_MEI_PXP
$SC --disable ITCO_WDT

echo "  [OK] ACPI"

# ==========================================================================
# PHASE 20: SUSPEND / POWER
# ==========================================================================
echo "[Phase 20] Suspend and power..."

$SC --enable SUSPEND
$SC --enable HIBERNATE_CALLBACKS
$SC --enable HIBERNATION

echo "  [OK] Suspend"

# ==========================================================================
# PHASE 21: NETWORKING / VPN
# ==========================================================================
echo "[Phase 21] Networking and VPN..."

$SC --enable NET
$SC --enable INET
$SC --enable IPV6
$SC --enable NETFILTER
$SC --enable NF_TABLES
$SC --module NF_CONNTRACK
$SC --module NF_NAT
$SC --module NFT_CT
$SC --module NFT_FIB
$SC --module NFT_REJECT

$SC --module TUN

# PPP for SSTP VPN
$SC --enable PPP
$SC --enable PPP_BSDCOMP
$SC --enable PPP_DEFLATE
$SC --enable PPP_MPPE
$SC --enable PPP_ASYNC
$SC --enable PPP_SYNC_TTY
$SC --enable PPP_MULTILINK
$SC --enable PPP_FILTER

echo "  [OK] Networking"

# ==========================================================================
# PHASE 22: FIRMWARE LOADING
# ==========================================================================
echo "[Phase 22] Firmware..."

$SC --enable FW_LOADER
$SC --enable FW_LOADER_USER_HELPER
$SC --set-str EXTRA_FIRMWARE ""

echo "  [OK] Firmware"

# ==========================================================================
# PHASE 23: EFI BOOT
# ==========================================================================
echo "[Phase 23] EFI boot..."

$SC --enable EFI
$SC --enable EFI_STUB
$SC --enable EFI_MIXED

echo "  [OK] EFI"

# ==========================================================================
# PHASE 24: CRYPTO
# ==========================================================================
echo "[Phase 24] Hardware crypto..."

$SC --module CRYPTO_AES_NI_INTEL
$SC --module CRYPTO_GHASH_CLMUL_NI_INTEL
$SC --module CRYPTO_POLYVAL_CLMUL_NI
$SC --module CRYPTO_SHA256_SSSE3
$SC --module CRYPTO_SHA512_SSSE3

echo "  [OK] Crypto"

# ==========================================================================
# PHASE 25: SECURITY
# ==========================================================================
echo "[Phase 25] Security..."

$SC --enable SECURITY
$SC --enable SECCOMP
$SC --enable SECURITY_YAMA
$SC --enable MITIGATION_PAGE_TABLE_ISOLATION
$SC --enable MITIGATION_RETPOLINE

echo "  [OK] Security"

# ==========================================================================
# PHASE 25.5: VMWARE GUEST DRIVERS
# ==========================================================================
echo "[Phase 25.5] VMware guest drivers..."

$SC --enable VMXNET3        # paravirtual NIC (boot-critical, =y)
$SC --enable VMWARE_VMCI    # Virtual Machine Communication Interface
$SC --enable VSOCKETS       # vsock: open-vm-tools prefers it over the backdoor
$SC --enable VMWARE_VMCI_VSOCKETS
$SC --enable VMWARE_BALLOON # memory balloon driver

$SC --enable HYPERVISOR_GUEST

echo "  [OK] VMware guest drivers"

# ==========================================================================
# PHASE 26: DISABLE UNNECESSARY HARDWARE
# ==========================================================================
echo "[Phase 26] Disabling unnecessary hardware..."

# CPU_SUP_AMD is a no-op: it is only visible under PROCESSOR_SELECT, which
# needs EXPERT, so it stays =y (verified 2026-12-23). Harmless — kept so the
# intent is recorded. AMD_IOMMU does take effect.
$SC --disable CPU_SUP_AMD
$SC --disable AMD_IOMMU
$SC --disable DRM_AMDGPU
$SC --disable DRM_RADEON
$SC --disable DRM_NOUVEAU

# Legacy / enterprise (not needed on desktop/laptop)
$SC --disable INFINIBAND
$SC --disable SOUND_OSS_CORE
$SC --disable PCMCIA
$SC --disable PARPORT

# iSCSI (not needed)
$SC --disable BE2ISCSI
$SC --disable BNX2I
$SC --disable CXGB4I
$SC --disable CXGB3I
$SC --disable QLA4XXX
$SC --disable SCSI_CXGB3_ISCSI
$SC --disable SCSI_CXGB4_ISCSI


# Apple (not present)
$SC --disable HID_APPLE
$SC --disable SENSORS_APPLESMC
$SC --disable APPLE_PROPERTIES
$SC --disable MACINTOSH_DRIVERS 2>/dev/null || true
$SC --disable SURFACE_PLATFORMS 2>/dev/null || true

echo "  [OK] Disabled"

# ==========================================================================
# DONE
# ==========================================================================
echo ""
echo "=== vmware-esxi67 kernel config applied ==="
echo ""
echo "Next steps:"
echo "  1. make olddefconfig              # resolve dependencies"
echo "  2. make menuconfig                # REVIEW CAREFULLY"
echo "  3. make -j9"
echo "  4. make modules_install"
echo "  5. make install"
echo ""
echo "Required firmware (check harvest section 7 + 14):"
echo "  Install sys-kernel/linux-firmware for all module-loaded drivers"
