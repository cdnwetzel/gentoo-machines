#!/bin/bash
# ============================================================================
# Post-Install Deep Verification
# ============================================================================
# Run after first boot to verify hardware, drivers, and services.
# Auto-detects machine from DMI. No arguments needed.
#
# Usage: sudo tools/verify-install.sh
# ============================================================================

[[ $EUID -ne 0 ]] && echo "ERROR: Must run as root (sudo)" && exit 1

FAIL=0
WARN=0

pass() { echo "  [OK]   $1"; }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }
warn() { echo "  [WARN] $1"; WARN=$((WARN + 1)); }

check_file()    { [ -f "$1" ] && pass "$2" || fail "$2 ($1 missing)"; }
check_dir()     { [ -d "$1" ] && pass "$2" || fail "$2 ($1 missing)"; }
check_cmd()     { command -v "$1" &>/dev/null && pass "$2" || fail "$2 ($1 not found)"; }
check_service() {
    if rc-status -a 2>/dev/null | grep -q "$1"; then
        pass "Service: $1"
    elif rc-update show 2>/dev/null | grep -q "$1"; then
        warn "Service $1 enabled but not running"
    else
        fail "Service $1 not enabled"
    fi
}
check_module() {
    if lsmod | grep -qw "$1"; then
        pass "Module: $1"
    elif [ -d "/sys/module/$1" ]; then
        pass "Module: $1 (built-in)"
    else
        warn "Module $1 not loaded"
    fi
}

# ============================================================================
# MACHINE DETECTION
# ============================================================================
echo "=== Post-Install Deep Verification ==="
echo ""

SYS_VENDOR=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)
PRODUCT=$(cat /sys/class/dmi/id/product_name 2>/dev/null)
CHASSIS=$(cat /sys/class/dmi/id/chassis_type 2>/dev/null)
HOSTNAME=$(hostname)

MACHINE="unknown"
HAS_NVIDIA=0
HAS_INTEL_GPU=0
HAS_WIFI=0
HAS_BLUETOOTH=0
IS_LAPTOP=0
HAS_BATTERY=0
WIFI_DRIVER=""

case "$PRODUCT" in
    *"XPS 15 9510"*)    MACHINE="xps-9510"; HAS_NVIDIA=1; HAS_INTEL_GPU=1; HAS_WIFI=1; HAS_BLUETOOTH=1; IS_LAPTOP=1; WIFI_DRIVER="iwlwifi" ;;
    *"XPS 13 9315"*)    MACHINE="xps-9315"; HAS_INTEL_GPU=1; HAS_WIFI=1; HAS_BLUETOOTH=1; IS_LAPTOP=1; WIFI_DRIVER="iwlwifi" ;;
    *"NUC11"*)          MACHINE="nuc11"; HAS_INTEL_GPU=1; HAS_WIFI=1; HAS_BLUETOOTH=1; WIFI_DRIVER="iwlwifi" ;;
    *"Surface Pro"*)    MACHINE="surface-pro-6"; HAS_INTEL_GPU=1; HAS_WIFI=1; HAS_BLUETOOTH=1; IS_LAPTOP=1; WIFI_DRIVER="mwifiex_pcie" ;;
    *"Precision T5810"*|*"Precision Tower 5810"*) MACHINE="precision-t5810"; HAS_NVIDIA=1 ;;
    *"Precision 7920"*) MACHINE="precision-7920"; HAS_NVIDIA=1 ;;
    *"Precision 7960"*) MACHINE="precision-7960"; HAS_NVIDIA=1 ;;
    *"MINI S"*)         MACHINE="beelink-minis"; HAS_INTEL_GPU=1; HAS_WIFI=1; HAS_BLUETOOTH=1; WIFI_DRIVER="iwlwifi" ;;
    *"OptiPlex 3090"*)  MACHINE="optiplex-3090"; HAS_NVIDIA=1; HAS_INTEL_GPU=1 ;;
    *"OptiPlex 3080"*)  MACHINE="optiplex-3080"; HAS_INTEL_GPU=1 ;;
esac

# MacBook detection via Apple vendor
if [[ "$SYS_VENDOR" == *"Apple"* ]]; then
    MACHINE="mbp-2015"; HAS_INTEL_GPU=1; HAS_WIFI=1; HAS_BLUETOOTH=1; IS_LAPTOP=1; WIFI_DRIVER="brcmfmac"
fi

# Hostname fallback for boards with generic DMI (e.g. ASRock "To Be Filled By O.E.M.")
if [[ "$MACHINE" == "unknown" ]]; then
    case "$HOSTNAME" in
        *"asrock-b550"*) MACHINE="asrock-b550"; HAS_NVIDIA=1; HAS_WIFI=1; HAS_BLUETOOTH=1; WIFI_DRIVER="iwlwifi" ;;
        # VMware DMI ("VMware7,1") is shared by every VM, so match the hostname
        *"vmware-esxi67"*) MACHINE="vmware-esxi67" ;;
    esac
fi

# Battery detection
[ -d /sys/class/power_supply/BAT0 ] || [ -d /sys/class/power_supply/BAT1 ] && HAS_BATTERY=1

echo "Machine: $MACHINE ($PRODUCT)"
echo "Vendor: $SYS_VENDOR"
echo "Hostname: $HOSTNAME"
echo ""

# ============================================================================
# 1. KERNEL & BOOT
# ============================================================================
echo "[1] Kernel & Boot"

KVER=$(uname -r)
pass "Kernel: $KVER"
# Kernel images may carry a machine suffix (e.g. vmlinuz-6.18.57-optiplex-3080)
ls /boot/vmlinuz-"$KVER"* >/dev/null 2>&1 && pass "Kernel image in /boot" || warn "Kernel image not found at /boot/vmlinuz-$KVER"
check_file /boot/grub/grub.cfg "GRUB config"

# Check for kernel errors
KERR=$(dmesg 2>/dev/null | grep -ciE 'error|fail' || true)
if [ "$KERR" -gt 20 ]; then
    warn "dmesg has $KERR error/fail lines — review with: dmesg | grep -iE 'error|fail'"
else
    pass "dmesg errors: $KERR (normal range)"
fi

# -march sanity: every ISA extension the make.conf -march enables must exist
# on this CPU, or GCC can emit instructions that SIGILL. Matters most under a
# hypervisor, where the guest sees fewer features than the host CPU's name
# implies (vmware-esxi67: host Cascade Lake, guest has no AVX-512 VNNI).
# Intrinsic-only extensions are skipped: GCC never emits them on its own.
MARCH=$(sed -n 's/^COMMON_FLAGS=.*-march=\([^ "]*\).*/\1/p' /etc/portage/make.conf 2>/dev/null | head -1)
if [[ -n "$MARCH" && "$MARCH" != "native" ]] && command -v gcc &>/dev/null; then
    isa() { gcc -march="$1" -Q --help=target 2>/dev/null | awk '$2=="[enabled]" && $1 ~ /^-m[a-z0-9]+$/ {print $1}' | sort; }
    EXTRA=$(comm -23 <(isa "$MARCH") <(isa native) | grep -vE '^-m(sgx|ptwrite|waitpkg|uintr|serialize|tsxldtrk|hreset|enqcmd|cldemote|movdiri|movdir64b|pconfig|wbnoinvd|rdpid|shstk|kl|widekl)$' | tr '\n' ' ')
    if [[ -z "$EXTRA" ]]; then
        pass "make.conf -march=$MARCH: every enabled ISA extension exists on this CPU"
    else
        warn "make.conf -march=$MARCH enables extensions this CPU lacks: ${EXTRA}— binaries may SIGILL (gcc -march=native resolves to: $(gcc -march=native -Q --help=target 2>/dev/null | awk '$1=="-march=" {print $2}'))"
    fi
fi

echo ""

# ============================================================================
# 2. GPU
# ============================================================================
echo "[2] GPU & Display"

# DRM devices
if [ -d /dev/dri ]; then
    CARDS=$(ls /dev/dri/card* 2>/dev/null | wc -l)
    RENDERS=$(ls /dev/dri/renderD* 2>/dev/null | wc -l)
    pass "DRM devices: ${CARDS} card(s), ${RENDERS} render node(s)"
else
    fail "No /dev/dri — GPU driver not loaded"
fi

if [ $HAS_INTEL_GPU -eq 1 ]; then
    check_module i915
    # Check i915 firmware loaded
    if dmesg 2>/dev/null | grep -q 'i915.*firmware'; then
        pass "i915 firmware loaded"
    else
        warn "i915 firmware status unclear (dmesg may have rotated)"
    fi
fi

if [ $HAS_NVIDIA -eq 1 ]; then
    check_module nvidia
    check_module nvidia_modeset
    if command -v nvidia-smi &>/dev/null; then
        if nvidia-smi &>/dev/null; then
            GPU_COUNT=$(nvidia-smi --query-gpu=count --format=csv,noheader 2>/dev/null | head -1)
            DRIVER_VER=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1)
            pass "nvidia-smi OK: ${GPU_COUNT:-?} GPU(s), driver ${DRIVER_VER:-?}"
        else
            fail "nvidia-smi failed"
        fi
    else
        fail "nvidia-smi not found"
    fi
    # Check nouveau not loaded
    if lsmod | grep -qw nouveau; then
        fail "nouveau loaded alongside nvidia — blacklist nouveau"
    else
        pass "nouveau not loaded"
    fi
fi

echo ""

# ============================================================================
# 3. NETWORKING
# ============================================================================
echo "[3] Networking"

if [ $HAS_WIFI -eq 1 ]; then
    check_module "$WIFI_DRIVER"
    # Check interface exists
    WLAN=$(ip -o link show 2>/dev/null | grep -oE 'wl[a-z0-9]+' | head -1)
    if [ -n "$WLAN" ]; then
        pass "WiFi interface: $WLAN"
        # Check firmware loaded
        case "$WIFI_DRIVER" in
            iwlwifi)    dmesg 2>/dev/null | grep -q 'iwlwifi.*loaded firmware' && pass "iwlwifi firmware loaded" || warn "iwlwifi firmware status unclear" ;;
            mwifiex*)   dmesg 2>/dev/null | grep -q 'mwifiex.*FW.*active' && pass "mwifiex firmware loaded" || warn "mwifiex firmware status unclear" ;;
            brcmfmac)   dmesg 2>/dev/null | grep -q 'brcmfmac.*firmware' && pass "brcmfmac firmware loaded" || warn "brcmfmac firmware status unclear" ;;
        esac
    else
        fail "No WiFi interface found"
    fi
fi

# Check Ethernet
ETH=$(ip -o link show 2>/dev/null | grep -oE 'e[nt][a-z0-9]+' | head -1)
if [ -n "$ETH" ]; then
    pass "Ethernet interface: $ETH"
fi

# NetworkManager state
if command -v nmcli &>/dev/null; then
    NM_STATE=$(nmcli general status 2>/dev/null | tail -1 | awk '{print $1}')
    if [ "$NM_STATE" = "connected" ]; then
        pass "NetworkManager: connected"
    elif [ "$NM_STATE" = "connecting" ]; then
        warn "NetworkManager: connecting (not yet connected)"
    else
        warn "NetworkManager state: $NM_STATE"
    fi
fi

echo ""

# ============================================================================
# 4. AUDIO
# ============================================================================
echo "[4] Audio"

if command -v aplay &>/dev/null; then
    ACARDS=$(aplay -l 2>/dev/null | grep -c '^card' || true)
    pass "ALSA: $ACARDS sound card(s)"
else
    warn "aplay not found"
fi

if command -v pw-cli &>/dev/null; then
    pass "PipeWire installed"
else
    warn "PipeWire (pw-cli) not found"
fi

echo ""

# ============================================================================
# 5. STORAGE & SWAP
# ============================================================================
echo "[5] Storage & Swap"

# zram
if [ -e /dev/zram0 ]; then
    ZRAM_SIZE=$(cat /sys/block/zram0/disksize 2>/dev/null)
    ZRAM_GB=$((ZRAM_SIZE / 1073741824))
    pass "zram0: ${ZRAM_GB}GB"
else
    warn "No zram device — check zram-init service"
fi

# Swap
SWAP_TOTAL=$(free -m 2>/dev/null | awk '/Swap:/ {print $2}')
if [ "$SWAP_TOTAL" -gt 0 ] 2>/dev/null; then
    pass "Swap: ${SWAP_TOTAL}MB active"
else
    warn "No swap active"
fi

# Root filesystem
ROOT_FS=$(df -T / 2>/dev/null | awk 'NR==2 {print $2}')
ROOT_USE=$(df -h / 2>/dev/null | awk 'NR==2 {print $5}')
pass "Root filesystem: $ROOT_FS ($ROOT_USE used)"

echo ""

# ============================================================================
# 6. SERVICES
# ============================================================================
echo "[6] Services"

# Core services all machines need
for svc in dbus NetworkManager elogind; do
    check_service "$svc"
done

# Display manager only applies to machines that ship one (headless boxes skip it)
if ls /etc/init.d/display-manager /etc/init.d/xdm >/dev/null 2>&1; then
    check_service display-manager
fi

# Conditional services
[ $IS_LAPTOP -eq 1 ] && check_service acpid
[ $HAS_BLUETOOTH -eq 1 ] && check_service bluetooth

# Machine-specific
case "$MACHINE" in
    xps-9510)       check_service thermald; check_service tlp ;;
    mbp-2015)       check_service mbpfan; check_service sshd ;;
    surface-pro-6)  check_service sshd ;;
    precision-t5810|precision-7920) check_service sshd ;;
    asrock-b550) check_service sshd ;;
    beelink-minis) check_service sshd; check_service thermald ;;
    optiplex-3090) check_service sshd ;;
    optiplex-3080) check_service sshd; check_service thermald; check_service earlyoom ;;
    vmware-esxi67) for s in sshd chronyd earlyoom vmware-tools xrdp xrdp-sesman; do check_service "$s"; done ;;
esac

echo ""

# ============================================================================
# 7. USER & PERMISSIONS
# ============================================================================
echo "[7] User & Permissions"

# Find the primary non-root user
PRIMARY_USER=$(grep -E '^[^:]+:[^:]+:1000:' /etc/passwd 2>/dev/null | cut -d: -f1)
if [ -n "$PRIMARY_USER" ]; then
    pass "Primary user: $PRIMARY_USER (UID 1000)"
    # Check groups
    USER_GROUPS=$(id -nG "$PRIMARY_USER" 2>/dev/null)
    for grp in wheel audio video input plugdev; do
        if echo "$USER_GROUPS" | grep -qw "$grp"; then
            pass "$PRIMARY_USER in group: $grp"
        else
            warn "$PRIMARY_USER not in group: $grp"
        fi
    done
    # Check sudo (main file or a drop-in under /etc/sudoers.d/)
    if grep -qE '^%wheel' /etc/sudoers /etc/sudoers.d/* 2>/dev/null; then
        pass "wheel group has sudo access"
    else
        fail "wheel group not in sudoers"
    fi
    # Home directory
    if [ -d "/home/$PRIMARY_USER" ]; then
        OWNER=$(stat -c '%U' "/home/$PRIMARY_USER" 2>/dev/null)
        [ "$OWNER" = "$PRIMARY_USER" ] && pass "/home/$PRIMARY_USER owned by $PRIMARY_USER" || fail "/home/$PRIMARY_USER owned by $OWNER"
    fi
else
    warn "No UID 1000 user found"
fi

echo ""

# ============================================================================
# 8. MACHINE-SPECIFIC CHECKS
# ============================================================================
echo "[8] Machine-Specific ($MACHINE)"

case "$MACHINE" in
    surface-pro-6)
        # Surface Aggregator Module
        check_module surface_aggregator
        # Battery via SAM
        if [ $HAS_BATTERY -eq 1 ]; then
            pass "Battery detected via power_supply"
        else
            warn "No battery detected — check SURFACE_BATTERY module"
        fi
        # WiFi resume hook
        check_file /etc/elogind/system-sleep/wifi-reload.sh "WiFi resume hook"
        # HiDPI
        if ls /home/*/.Xresources &>/dev/null; then
            pass "Xresources (HiDPI)"
        else
            warn "No .Xresources found for HiDPI"
        fi
        ;;
    mbp-2015)
        # Apple SMC
        check_module applesmc
        # Fan control
        if [ -f /etc/mbpfan.conf ]; then
            pass "mbpfan.conf exists"
        else
            fail "mbpfan.conf missing"
        fi
        # SMC sensors
        SENSORS=$(ls /sys/devices/platform/applesmc.768/temp*_input 2>/dev/null | wc -l)
        if [ "$SENSORS" -gt 0 ]; then
            pass "applesmc: $SENSORS temperature sensors"
        else
            warn "applesmc sensors not found"
        fi
        ;;
    xps-9510)
        # NVIDIA + Intel hybrid
        if [ $HAS_NVIDIA -eq 1 ] && [ $HAS_INTEL_GPU -eq 1 ]; then
            pass "Hybrid GPU: Intel + NVIDIA"
        fi
        check_file /usr/local/bin/prime-run "PRIME run script"
        # TLP
        if command -v tlp-stat &>/dev/null; then
            pass "TLP installed"
        else
            warn "TLP not found"
        fi
        # --- AI verifier role ---
        # RAPL power cap (powercap-profile)
        RAPL_PL1=$(cat /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw 2>/dev/null)
        if [ -n "$RAPL_PL1" ]; then
            if [ "$RAPL_PL1" -le 40000000 ] 2>/dev/null; then
                pass "RAPL PL1 capped: $((RAPL_PL1 / 1000000))W (powercap-profile active)"
            else
                warn "RAPL PL1 uncapped at $((RAPL_PL1 / 1000000))W — powercap-profile may not be running"
            fi
        else
            warn "RAPL PL1 sysfs unreadable — INTEL_RAPL module?"
        fi
        # Ollama service + model
        if rc-service ollama status &>/dev/null; then
            pass "Service: ollama (verifier)"
            if curl -fsS --max-time 3 http://localhost:11434/api/tags 2>/dev/null \
                | grep -q 'qwen2.5:3b'; then
                pass "Verifier model qwen2.5:3b available"
            else
                warn "Ollama up but verifier model not loaded (pull qwen2.5:3b-instruct-q4_K_M)"
            fi
        else
            warn "Service ollama not running (verifier role inactive)"
        fi
        # Firewall service + ruleset for the verifier port
        if rc-service nftables-ollama status &>/dev/null; then
            pass "Service: nftables-ollama"
        else
            fail "Service nftables-ollama not running (verifier port unprotected)"
        fi
        if nft list table inet ollama_fw &>/dev/null; then
            PEERS=$(nft list set inet ollama_fw OLLAMA_PEERS 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | grep -v '^127\.' | wc -l)
            if [ "$PEERS" -gt 0 ]; then
                pass "Ollama firewall: $PEERS peer(s) allowed"
            else
                warn "Ollama firewall loaded but no non-localhost peers set"
            fi
        else
            fail "Ollama firewall table not loaded (verifier port wide open)"
        fi
        ;;
    precision-t5810|precision-7920)
        # ECC memory
        if [ -d /sys/devices/system/edac/mc ]; then
            MC_COUNT=$(ls -d /sys/devices/system/edac/mc/mc* 2>/dev/null | wc -l)
            pass "EDAC: $MC_COUNT memory controller(s)"
            # Check for uncorrectable errors
            UE=$(cat /sys/devices/system/edac/mc/mc*/ue_count 2>/dev/null | awk '{s+=$1}END{print s+0}')
            CE=$(cat /sys/devices/system/edac/mc/mc*/ce_count 2>/dev/null | awk '{s+=$1}END{print s+0}')
            pass "ECC errors: $CE correctable, $UE uncorrectable"
            [ "$UE" -gt 0 ] && fail "UNCORRECTABLE ECC ERRORS DETECTED — replace faulty DIMM"
        else
            warn "EDAC not available"
        fi
        ;;
    asrock-b550)
        # AMD thermal — k10temp
        check_module k10temp
        # AMD CCP/PSP
        check_module ccp
        # AMD pinctrl
        check_module pinctrl_amd
        # zram
        if [ -b /dev/zram0 ] && [ "$(cat /sys/block/zram0/disksize 2>/dev/null)" -gt 0 ]; then
            ZRAM_SIZE=$(($(cat /sys/block/zram0/disksize) / 1024 / 1024 / 1024))
            pass "zram0: ${ZRAM_SIZE}GB"
        else
            warn "zram0 not active — check zram-init config"
        fi
        ;;
    optiplex-3090)
        # Hybrid Intel UHD 630 + NVIDIA RTX A1000 (desktop, no Optimus)
        if [ $HAS_NVIDIA -eq 1 ] && [ $HAS_INTEL_GPU -eq 1 ]; then
            pass "Hybrid GPU: Intel UHD 630 + NVIDIA A1000"
        fi
        # NVIDIA Ampere (kernel-open eligible)
        if lsmod | grep -q '^nvidia'; then
            NV_VER=$(cat /sys/module/nvidia/version 2>/dev/null)
            [ -n "$NV_VER" ] && pass "nvidia driver: $NV_VER" || warn "nvidia module loaded but version unknown"
        fi
        # Realtek wired Ethernet
        check_module r8169
        ETH_LINK=$(ip -o link show 2>/dev/null | grep -oE 'e[nt][a-z0-9]+' | head -1)
        if [ -n "$ETH_LINK" ]; then
            CARRIER=$(cat /sys/class/net/"$ETH_LINK"/carrier 2>/dev/null)
            [ "$CARRIER" = "1" ] && pass "Ethernet $ETH_LINK: link up" || warn "Ethernet $ETH_LINK: no carrier"
        fi
        # zram (constrained 16GB build)
        if [ -b /dev/zram0 ] && [ "$(cat /sys/block/zram0/disksize 2>/dev/null)" -gt 0 ]; then
            ZRAM_SIZE=$(($(cat /sys/block/zram0/disksize) / 1024 / 1024 / 1024))
            pass "zram0: ${ZRAM_SIZE}GB"
        else
            warn "zram0 not active — check zram-init config"
        fi
        ;;
    optiplex-3080)
        # Intel UHD 630 (Comet Lake), headless automation host
        check_module i915
        # Realtek wired Ethernet (only NIC)
        check_module r8169
        ETH_LINK=$(ip -o link show 2>/dev/null | grep -oE 'e[nt][a-z0-9]+' | head -1)
        if [ -n "$ETH_LINK" ]; then
            CARRIER=$(cat /sys/class/net/"$ETH_LINK"/carrier 2>/dev/null)
            [ "$CARRIER" = "1" ] && pass "Ethernet $ETH_LINK: link up" || warn "Ethernet $ETH_LINK: no carrier"
        fi
        # zram
        if [ -b /dev/zram0 ] && [ "$(cat /sys/block/zram0/disksize 2>/dev/null)" -gt 0 ]; then
            ZRAM_SIZE=$(($(cat /sys/block/zram0/disksize) / 1024 / 1024 / 1024))
            pass "zram0: ${ZRAM_SIZE}GB"
        else
            warn "zram0 not active — check zram-init config"
        fi
        # always-on: elogind must ignore suspend/hibernate/lid (headless server)
        if grep -q "IdleAction=ignore" /etc/elogind/logind.conf.d/always-on.conf 2>/dev/null; then
            pass "always-on: elogind sleep/suspend disabled"
        else
            fail "always-on.conf missing or IdleAction!=ignore — automation host must never sleep"
        fi
        ;;
    beelink-minis)
        # Intel Jasper Lake iGPU
        check_module i915
        # Realtek Ethernet (primary network)
        check_module r8169
        ETH_LINK=$(ip -o link show 2>/dev/null | grep -oE 'e[nt][a-z0-9]+' | head -1)
        if [ -n "$ETH_LINK" ]; then
            CARRIER=$(cat /sys/class/net/"$ETH_LINK"/carrier 2>/dev/null)
            [ "$CARRIER" = "1" ] && pass "Ethernet $ETH_LINK: link up" || warn "Ethernet $ETH_LINK: no carrier"
        fi
        # AHCI/SATA storage (no NVMe on this board)
        check_module ahci
        # Audio — HDA Intel Jasperlake
        check_module snd_hda_intel
        # zram
        if [ -b /dev/zram0 ] && [ "$(cat /sys/block/zram0/disksize 2>/dev/null)" -gt 0 ]; then
            ZRAM_SIZE=$(($(cat /sys/block/zram0/disksize) / 1024 / 1024 / 1024))
            pass "zram0: ${ZRAM_SIZE}GB"
        else
            warn "zram0 not active — check zram-init config"
        fi
        ;;
    vmware-esxi67)
        # VMware paravirtual drivers — all built-in (no initramfs; PVSCSI is the root disk path)
        for m in vmw_pvscsi vmxnet3 vmwgfx vmw_vmci vmw_balloon; do check_module "$m"; done
        if pgrep -x vmtoolsd &>/dev/null; then
            pass "vmtoolsd running (ESXi graceful shutdown + guest info)"
        else
            fail "vmtoolsd not running — ESXi cannot shut this guest down cleanly"
        fi
        # chrony owns the clock; VMware periodic timesync would fight it
        TS=$(vmware-toolbox-cmd timesync status 2>/dev/null || true)
        [ "$TS" = "Disabled" ] && pass "VMware timesync disabled (chrony owns the clock)" \
            || warn "VMware timesync is '${TS:-unknown}' — vmware-toolbox-cmd timesync disable"
        # xrdp is the primary desktop path; it comes from GURU, which must sync
        grep -qE '^auto-sync *= *yes' /etc/portage/repos.conf/guru.conf 2>/dev/null \
            && pass "GURU overlay auto-syncs (xrdp security updates arrive)" \
            || warn "GURU auto-sync off — xrdp (network-facing) never updates on emerge --sync"
        grep -qE '^AllowRootLogin *= *false' /etc/xrdp/sesman.ini 2>/dev/null \
            && pass "xrdp: root login refused" \
            || warn "xrdp: AllowRootLogin is not false (root can log in over RDP)"
        # startwm.sh -> xinitrc -> chooser.sh reads XSESSION, never ~/.xsession;
        # unset means a twm/xterm failsafe that isn't installed, so RDP drops at once
        XS=$(sh -c '. /etc/profile >/dev/null 2>&1; /etc/X11/chooser.sh' 2>/dev/null)
        [ -n "$XS" ] && pass "xrdp session resolves to $XS" \
            || fail "XSESSION unset — RDP sessions exit right after login (echo 'XSESSION=\"Xfce4\"' > /etc/env.d/90xsession; env-update)"
        [ -e /root/FIRST-LOGIN-PASSWORDS.txt ] \
            && warn "/root/FIRST-LOGIN-PASSWORDS.txt still present — delete it once passwords are changed" \
            || pass "No leftover first-login password file"
        # always-on: ESXi owns power state; the guest must never suspend itself
        grep -q "IdleAction=ignore" /etc/elogind/logind.conf.d/always-on.conf 2>/dev/null \
            && pass "always-on: elogind sleep/suspend disabled" \
            || fail "always-on.conf missing — a suspended guest looks hung to ESXi"
        ;;
    *)
        echo "  No machine-specific checks for: $MACHINE"
        ;;
esac

echo ""

# ============================================================================
# SUMMARY
# ============================================================================
echo "=========================================="
echo "  RESULTS: $FAIL failure(s), $WARN warning(s)"
echo "=========================================="
if [ $FAIL -eq 0 ]; then
    echo "  System looks good!"
else
    echo "  Review failures above before relying on this system."
fi

exit $FAIL
