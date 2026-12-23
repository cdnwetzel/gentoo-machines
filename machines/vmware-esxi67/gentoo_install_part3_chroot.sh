#!/bin/bash
# ============================================================================
# gentoo_install_part3_chroot.sh - ONE-SHOT chroot install
# VMware / vmware-esxi67 - Run INSIDE the chroot
# ============================================================================
# USAGE:
#   sudo chroot /mnt/gentoo /bin/bash
#   source /etc/profile
#   bash /root/gentoo_install_part3_chroot.sh
# ============================================================================
# Adapted from machines/optiplex-3080/gentoo_install_part3_chroot.sh
# (2026-12-22) with desktop phases from xps-9510 and VMware guest integration.
#
# AS-BUILT HISTORY (see STATUS.md):
#   - Run unattended from a Fedora 45 live console on the VM itself. part1
#     (partitioning) and part2 (stage3 + config staging) lived only in that
#     live session's RAM and were lost; this script was recovered from /root.
#   - The first run died in [6.2]: xrdp/xorgxrdp left ::gentoo for GURU. It was
#     finished with a one-off resume script. Both fixes are folded in below
#     ([5.3] GURU, [8.1] vmware-tools init name), so this runs straight through.
#   - The random first-login passwords were only readable from inside the VM,
#     which locked the owner out until a GRUB init=/bin/bash reset. [4.6] now
#     installs SSH keys from $CONFIGS/authorized_keys when that file exists.
#
# $CONFIGS must hold: kernel_config.sh, kconfig-lint.sh, world, grub,
# zram-init.conf, earlyoom.conf, sysctl-performance.conf, guru.conf,
# lightdm.conf (shared/), and optionally authorized_keys (public keys only).
# ============================================================================

# NOTE: no `-u` (nounset) — /etc/profile.d files reference unbound vars.
set -eo pipefail

MACHINE="vmware-esxi67"
HOSTNAME_SHORT="vmware-esxi67"
CONFIGS="/root/${MACHINE}-configs"
TIMEZONE="America/New_York"
read -rp "Username for desktop user [chris]: " USERNAME
USERNAME="${USERNAME:-chris}"
NPROC=$(nproc)

echo "============================================================"
echo "=== VMware / vmware-esxi67 — One-Shot Chroot Install ==="
echo "============================================================"

if [[ ! -f "$CONFIGS/kernel_config.sh" ]]; then
    echo "ERROR: Config files not found at $CONFIGS"
    echo "Are you inside the chroot? Did part2 run?"
    exit 1
fi


# ============================================================================
# PHASE 1: Bootstrap
# ============================================================================
echo ""
echo "=== PHASE 1: Bootstrap ==="

source /etc/profile
export PS1="(chroot) ${PS1:-}"

echo "[1.1] Syncing portage tree..."
emerge-webrsync
emerge --sync

echo "[1.2] Setting profile..."
eselect profile list
eselect profile set default/linux/amd64/23.0/desktop 2>/dev/null || eselect profile set default/linux/amd64/23.0

echo "[1.3] Updating @world with USE flags..."
emerge --verbose --update --deep --newuse @world

echo "[OK] Phase 1 complete."

# ============================================================================
# PHASE 2: Kernel + Firmware
# ============================================================================
echo ""
echo "=== PHASE 2: Kernel + Firmware ==="

echo "[2.1] Installing kernel sources and firmware..."
emerge --verbose sys-kernel/gentoo-sources \
    sys-kernel/linux-firmware \
    sys-firmware/intel-microcode \
    sys-kernel/installkernel

echo "[2.2] Selecting kernel..."
eselect kernel list
eselect kernel set 1
ls -l /usr/src/linux

echo "[2.3] Configuring kernel..."
cd /usr/src/linux
if [[ -f "$CONFIGS/base.config" ]]; then
    cp "$CONFIGS/base.config" .config
    echo "  [OK] Base config copied"
else
    echo "  [INFO] No base.config — starting from defconfig"
    make defconfig
fi

bash "$CONFIGS/kernel_config.sh"

if [[ -x "$CONFIGS/kconfig-lint.sh" ]]; then
    echo ""
    echo "[2.3.5] Linting kernel_config.sh against /usr/src/linux..."
    if ! bash "$CONFIGS/kconfig-lint.sh" "$CONFIGS/kernel_config.sh" /usr/src/linux; then
        echo ""
        echo "  *** kconfig-lint reported FAIL severity issues above. ***"
        read -p "  Continue with kernel build anyway? (y/N): " lint_continue
        [[ "$lint_continue" == "y" || "$lint_continue" == "Y" ]] || exit 1
    fi
fi

echo "[2.4] Resolving kernel config dependencies..."
make olddefconfig

echo ""
read -p "Open menuconfig for review? (y/N): " do_menuconfig
if [[ "$do_menuconfig" == "y" || "$do_menuconfig" == "Y" ]]; then
    make menuconfig
fi

echo "[2.5] Building kernel (make -j$NPROC)..."
make -j"$NPROC"

echo "[2.6] Installing kernel modules..."
make modules_install

echo "[2.7] Installing kernel..."
make install

echo "[2.8] Verifying kernel installation..."
ls -la /boot/vmlinuz-* /boot/config-* /boot/System.map-*

echo "[OK] Phase 2 complete."

# ============================================================================
# PHASE 3: Bootloader (GRUB)
# ============================================================================
echo ""
echo "=== PHASE 3: Bootloader ==="

echo "[3.1] Installing GRUB..."
emerge --verbose sys-boot/grub

echo "[3.2] Installing GRUB to EFI..."
grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=Gentoo

# EFI fallback path — some firmwares only boot EFI/Boot/bootx64.efi
echo "[3.2.1] Copying GRUB to EFI fallback path..."
mkdir -p /boot/efi/EFI/Boot
cp /boot/efi/EFI/Gentoo/grubx64.efi /boot/efi/EFI/Boot/bootx64.efi

echo "[3.3] Installing GRUB defaults..."
if [[ -f "$CONFIGS/grub" ]]; then
    cp "$CONFIGS/grub" /etc/default/grub
    echo "  [OK] /etc/default/grub installed"
else
    echo "  [WARN] No grub defaults found — using distribution defaults"
fi

echo "[3.4] Generating GRUB config..."
grub-mkconfig -o /boot/grub/grub.cfg

echo "[3.5] Verifying GRUB sees kernel..."
grep menuentry /boot/grub/grub.cfg

echo "[OK] Phase 3 complete."

# ============================================================================
# PHASE 4: System Configuration
# ============================================================================
echo ""
echo "=== PHASE 4: System Configuration ==="

echo "[4.1] Setting timezone to $TIMEZONE..."
ln -sf /usr/share/zoneinfo/$TIMEZONE /etc/localtime

echo "[4.2] Configuring locale..."
sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
grep -q "^en_US.UTF-8 UTF-8" /etc/locale.gen || echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
locale-gen
eselect locale set en_US.utf8
env-update && source /etc/profile

echo "[4.3] Setting hostname..."
echo "$HOSTNAME_SHORT" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1       localhost
::1             localhost
127.0.1.1       ${HOSTNAME_SHORT}.localdomain ${HOSTNAME_SHORT}
EOF

# --- Passwords (automated build: random, expired at first login) ---
echo "[4.4] Setting root password..."
ROOT_PW=$(openssl rand -base64 18 | tr -dc 'a-zA-Z0-9' | head -c 16)
echo "root:${ROOT_PW}" | chpasswd
passwd -e root || true

groupadd -f plugdev

echo "[4.5] Creating user '$USERNAME'..."
useradd -m -G wheel,audio,video,usb,input,plugdev -s /bin/bash "$USERNAME"
USER_PW=$(openssl rand -base64 18 | tr -dc 'a-zA-Z0-9' | head -c 16)
echo "${USERNAME}:${USER_PW}" | chpasswd
passwd -e "$USERNAME" || true
echo "%wheel ALL=(ALL:ALL) ALL" >> /etc/sudoers

cat > /root/FIRST-LOGIN-PASSWORDS.txt <<EOF
# vmware-esxi67 initial credentials (generated $(date))
# Both accounts are EXPIRED — you will be forced to set a new password
# at first login.
root:${ROOT_PW}
${USERNAME}:${USER_PW}
EOF
chmod 600 /root/FIRST-LOGIN-PASSWORDS.txt

echo "[4.6] Installing SSH public keys (if provided)..."
if [[ -s "$CONFIGS/authorized_keys" ]]; then
    for home in /root "/home/$USERNAME"; do
        install -d -m 700 "$home/.ssh"
        install -m 600 "$CONFIGS/authorized_keys" "$home/.ssh/authorized_keys"
    done
    chown -R "$USERNAME:$USERNAME" "/home/$USERNAME/.ssh"
    echo "  [OK] Keys installed for root and $USERNAME"
else
    echo "  [WARN] No $CONFIGS/authorized_keys — first access depends on the"
    echo "         passwords in /root/FIRST-LOGIN-PASSWORDS.txt. Copy them off"
    echo "         this console NOW (the summary at the end prints them again)."
fi

echo "[4.7] Relaxing pam_faillock (home machine: 10 attempts, 5 min lockout)..."
sed -i 's/pam_faillock.so preauth/pam_faillock.so preauth deny=10 unlock_time=300/' /etc/pam.d/system-auth || true
sed -i 's/pam_faillock.so authfail/pam_faillock.so authfail deny=10 unlock_time=300/' /etc/pam.d/system-auth || true

echo "[OK] Phase 4 complete."

# ============================================================================
# PHASE 5: Networking
# ============================================================================
echo ""
echo "=== PHASE 5: Networking ==="

echo "[5.1] Installing networking packages (wired-only VM)..."
emerge --verbose net-misc/networkmanager \
    net-misc/dhcpcd \
    gnome-extra/nm-applet

echo "[5.2] Enabling NetworkManager..."
rc-update add NetworkManager default

echo "[5.3] Enabling GURU overlay (xrdp/xorgxrdp moved there from ::gentoo)..."
emerge --verbose --oneshot --noreplace dev-vcs/git
mkdir -p /etc/portage/repos.conf
cp "$CONFIGS/guru.conf" /etc/portage/repos.conf/guru.conf
emaint sync -r guru

echo "[OK] Phase 5 complete."

# ============================================================================
# PHASE 6: All Remaining Packages
# ============================================================================
echo ""
echo "=== PHASE 6: All Packages ==="

echo "[6.1] Installing world file..."
cp "$CONFIGS/world" /var/lib/portage/world

echo "[6.2] Installing all packages (may take 2-4 hours)..."
emerge --verbose --update --deep --newuse @world

echo ""
echo "[6.3] Merging updated config files..."
dispatch-conf || echo "  [WARN] dispatch-conf failed — run manually"

echo "[OK] Phase 6 complete."

# ============================================================================
# PHASE 7: Portage Infrastructure
# ============================================================================
echo ""
echo "=== PHASE 7: Portage Infrastructure ==="

mkdir -p /var/tmp/portage /var/tmp/portage-disk
chown portage:portage /var/tmp/portage /var/tmp/portage-disk

echo "[7.1] Verifying package.env..."
cat /etc/portage/package.env 2>/dev/null || echo "  [WARN] package.env not found"
cat /etc/portage/env/notmpfs.conf 2>/dev/null || echo "  [WARN] notmpfs.conf not found"

echo "[7.2] Setting up ccache..."
mkdir -p /var/cache/ccache
chown root:portage /var/cache/ccache
chmod 2775 /var/cache/ccache

echo "[OK] Phase 7 complete."

# ============================================================================
# PHASE 8: OpenRC Services
# ============================================================================
echo ""
echo "=== PHASE 8: OpenRC Services ==="

rc-update add dbus default
rc-update add elogind boot
rc-update add acpid default
rc-update add cronie default
rc-update add sshd default
rc-update add metalog default
rc-update add local default
rc-update add netmount default
rc-update add zram-init default
rc-update add chronyd default
rc-update add earlyoom default
rc-update add display-manager default

# [8.1] VMware Tools daemon (graceful shutdown, guest info, heartbeat).
# open-vm-tools 13 ships /etc/init.d/vmware-tools (runs vmtoolsd -b); the
# first run checked for "vmtoolsd" and silently enabled nothing.
if [[ -f /etc/init.d/vmware-tools ]]; then
    rc-update add vmware-tools default
    echo "  [OK] vmware-tools enabled"
else
    echo "  [WARN] /etc/init.d/vmware-tools missing — is open-vm-tools installed?"
fi

echo "[8.2] Enabling SSH pubkey authentication..."
sed -i 's/^#PubkeyAuthentication.*/PubkeyAuthentication yes/' /etc/ssh/sshd_config

echo ""
echo "[8.3] Current runlevels:"
echo "  Default:"; rc-update show default
echo "  Boot:";    rc-update show boot

echo "[OK] Phase 8 complete."

# ============================================================================
# PHASE 9: Display Manager (LightDM + XFCE)
# ============================================================================
echo ""
echo "=== PHASE 9: LightDM + XFCE ==="

echo "[9.1] Checking XFCE session file..."
ls /usr/share/xsessions/ 2>/dev/null || echo "  [WARN] No xsessions directory!"
grep -E "^Exec=|^DesktopNames=" /usr/share/xsessions/xfce.desktop 2>/dev/null || echo "  WARNING: xfce.desktop not found!"

echo "[9.2] Installing LightDM config..."
if [[ -f "$CONFIGS/lightdm.conf" ]]; then
    cp "$CONFIGS/lightdm.conf" /etc/lightdm/lightdm.conf
    echo "  [OK] lightdm.conf installed"
else
    sed -i 's/^#user-session=.*/user-session=xfce/' /etc/lightdm/lightdm.conf 2>/dev/null || true
    sed -i 's/^#session-wrapper=.*/session-wrapper=\/etc\/lightdm\/Xsession/' /etc/lightdm/lightdm.conf 2>/dev/null || true
fi

echo "[9.3] Setting display manager..."
sed -i 's/DISPLAYMANAGER=".*"/DISPLAYMANAGER="lightdm"/' /etc/conf.d/display-manager 2>/dev/null || \
    echo 'DISPLAYMANAGER="lightdm"' > /etc/conf.d/display-manager

echo ""
echo "[OK] Phase 9 complete."

# ============================================================================
# PHASE 10: Audio (PipeWire)
# ============================================================================
echo ""
echo "=== PHASE 10: PipeWire Audio ==="

echo "[10.1] Verifying PipeWire installation..."
qlist -I media-video/pipewire && echo "  [OK] PipeWire installed" || echo "  [FAIL] PipeWire missing!"
qlist -I media-video/wireplumber && echo "  [OK] WirePlumber installed" || echo "  [FAIL] WirePlumber missing!"

echo "[10.2] PipeWire autostart configured via gentoo-pipewire-launcher"
echo "  Will be set up by restore-desktop.sh after first login"

echo ""
echo "[OK] Phase 10 complete."

# ============================================================================
# PHASE 11: Machine-specific Hardware (VMware guest)
# ============================================================================
echo ""
echo "=== PHASE 11: Hardware ==="

echo "[11.1] Configuring zram-init..."
[[ -f "$CONFIGS/zram-init.conf" ]] && cp "$CONFIGS/zram-init.conf" /etc/conf.d/zram-init

echo "[11.2] Configuring earlyoom..."
[[ -f "$CONFIGS/earlyoom.conf" ]] && cp "$CONFIGS/earlyoom.conf" /etc/conf.d/earlyoom

echo "[11.3] Installing sysctl tuning..."
[[ -f "$CONFIGS/sysctl-performance.conf" ]] && \
    cp "$CONFIGS/sysctl-performance.conf" /etc/sysctl.d/99-${MACHINE}-performance.conf

echo "[11.4] Verifying VMware guest drivers in kernel..."
FAIL_K=0
grep -q "CONFIG_VMWARE_PVSCSI=y" /boot/config-* || { echo "  [FAIL] PVSCSI not built-in!"; FAIL_K=1; }
grep -q "CONFIG_VMXNET3=y" /boot/config-*       || { echo "  [FAIL] VMXNET3 not built-in!"; FAIL_K=1; }
grep -q "CONFIG_DRM_VMWGFX=y" /boot/config-*    || { echo "  [FAIL] DRM_VMWGFX not built-in!"; FAIL_K=1; }
[[ $FAIL_K -eq 0 ]] && echo "  [OK] PVSCSI + VMXNET3 + vmwgfx all built-in"

echo "[11.4b] Configuring RDP server (xrdp + xorgxrdp)..."
if qlist -I net-misc/xrdp &>/dev/null; then
    # RDP logins land in XFCE. Gentoo's /etc/xrdp/startwm.sh sources
    # /etc/X11/xinit/xinitrc, which picks the session from XSESSION via
    # /etc/X11/chooser.sh and never reads ~/.xsession. With XSESSION unset it
    # falls back to twm+xterm, which aren't installed, so the session exits
    # a second after login ("Configuring remote session", then gone).
    # As-built 2026-12-22 wrote ~/.xsession only and hit exactly that.
    echo 'XSESSION="Xfce4"' > /etc/env.d/90xsession
    env-update
    echo "  [OK] XSESSION=Xfce4 (/etc/env.d/90xsession)"
    # Root gets SSH keys only; refuse it over RDP
    sed -i 's/^AllowRootLogin *=.*/AllowRootLogin=false/' /etc/xrdp/sesman.ini
    # xorgxrdp provides the Xorg backend session in xrdp.ini
    for svc in xrdp-sesman xrdp; do
        if [[ -f "/etc/init.d/$svc" ]]; then
            rc-update add "$svc" default
            echo "  [OK] $svc enabled"
        fi
    done
    grep -q "xorgxrdp" /var/lib/portage/world && echo "  [OK] xorgxrdp in world"
else
    echo "  [WARN] xrdp not installed — check emerge output above"
fi

# Always-on (no lid/suspend handling)
echo "[11.5] Configuring always-on (no sleep/suspend)..."
mkdir -p /etc/elogind/logind.conf.d
cat > /etc/elogind/logind.conf.d/always-on.conf <<'ALWAYSON'
[Login]
HandleSuspendKey=ignore
HandleSuspendKeyLongPress=ignore
HandleHibernateKey=ignore
HandleHibernateKeyLongPress=ignore
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
IdleAction=ignore
ALWAYSON

echo "[OK] Phase 11 complete."

# ============================================================================
# PHASE 12: fstab (already generated by part2)
# ============================================================================
echo ""
echo "=== PHASE 12: fstab ==="
cat /etc/fstab
echo "[OK] Phase 12 complete."

# ============================================================================
# PHASE 13: Pre-reboot Verification
# ============================================================================
echo ""
echo "=== PHASE 13: Pre-reboot Verification ==="

FAIL=0; WARN=0

ls /boot/vmlinuz-* &>/dev/null && echo "[OK] Kernel installed" || { echo "[FAIL] No kernel!"; FAIL=$((FAIL+1)); }
grep -q menuentry /boot/grub/grub.cfg 2>/dev/null && echo "[OK] GRUB configured" || { echo "[FAIL] GRUB!"; FAIL=$((FAIL+1)); }
ls /boot/efi/EFI/Boot/bootx64.efi &>/dev/null && echo "[OK] EFI fallback copied" || echo "[WARN] No EFI fallback"

UUID_COUNT=$(grep -c UUID /etc/fstab || true)
[[ $UUID_COUNT -ge 3 ]] && echo "[OK] $UUID_COUNT UUID entries in fstab" || { echo "[FAIL] fstab missing entries!"; FAIL=$((FAIL+1)); }

qlist -I net-misc/networkmanager     &>/dev/null && echo "[OK] NetworkManager" || { echo "[FAIL] NetworkManager!"; FAIL=$((FAIL+1)); }
qlist -I app-emulation/open-vm-tools &>/dev/null && echo "[OK] open-vm-tools" || { echo "[WARN] open-vm-tools not installed"; }
qlist -I net-misc/xrdp           &>/dev/null && echo "[OK] xrdp" || { echo "[WARN] xrdp not installed"; }

for svc in dbus NetworkManager acpid cronie sshd earlyoom zram-init display-manager xrdp; do
    rc-update show default 2>/dev/null | grep -q "$svc" && echo "[OK] $svc enabled" || { echo "[FAIL] $svc NOT enabled!"; FAIL=$((FAIL+1)); }
done
rc-update show boot 2>/dev/null | grep -q elogind  && echo "[OK] elogind enabled"  || { echo "[FAIL] elogind!"; FAIL=$((FAIL+1)); }

grep -q "IdleAction=ignore" /etc/elogind/logind.conf.d/always-on.conf 2>/dev/null && echo "[OK] always-on (no sleep)" || { echo "[FAIL] always-on.conf!"; FAIL=$((FAIL+1)); }

id "$USERNAME" &>/dev/null && echo "[OK] User $USERNAME exists" || { echo "[FAIL] User!"; FAIL=$((FAIL+1)); }
groups "$USERNAME" 2>/dev/null | grep -q video && echo "[OK] $USERNAME in video group" || { echo "[FAIL] video group!"; FAIL=$((FAIL+1)); }
grep -q "^%wheel" /etc/sudoers 2>/dev/null && echo "[OK] sudo for wheel" || { echo "[FAIL] sudo!"; FAIL=$((FAIL+1)); }

echo ""
echo "============================================================"
if [[ $FAIL -eq 0 ]]; then
    echo "=== ALL CHECKS PASSED ($WARN warnings) ==="
    echo "============================================================"
    echo ""
    echo "Initial credentials (also in /root/FIRST-LOGIN-PASSWORDS.txt):"
    cat /root/FIRST-LOGIN-PASSWORDS.txt
    echo ""
    echo "Safe to exit chroot and reboot:"
    echo "  exit"
    echo "  umount -l /mnt/gentoo/dev{/shm,/pts,}"
    echo "  umount -R /mnt/gentoo"
    echo "  reboot"
    echo ""
    echo "Post-boot:"
    echo "  - Restore desktop: bash ~/gentoo-machines/shared/restore-desktop.sh"
    echo "  - Run tools/verify-install.sh for full verification"
else
    echo "=== $FAIL CHECKS FAILED ($WARN warnings) ==="
    echo "============================================================"
    echo "FIX FAILURES ABOVE BEFORE REBOOTING"
fi
