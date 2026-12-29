# vmware-esxi67 — STATUS

Role: XFCE desktop / RDP workstation running as a VMware ESXi 6.7 guest. It's the fleet's first VM.
**INSTALLED 2026-12-22, VERIFIED AND HARDENED 2026-12-23.** `tools/verify-install.sh` exits 0
(0 failures, 1 warning: the harmless PCIe bridge-window dmesg lines). `update-system.sh check`/`verify`
and `deploy-portage.sh` detect the machine; repo and live portage config agree.
**Rebuilt 2026-12-23 with `-march=skylake-avx512`**: 840/840 packages, 0 failures (finding 1 closed).
**Verified again 2026-12-28 after cleanup: `verify-install.sh` 0 failures, 1 warning (harmless PCIe bridge-window dmesg lines).** Open: disable root SSH (finding 5).
**Workloads added 2026-12-28** (see Workloads): WebKitGTK 4.1, PowerShell 7, CIFS, ODBC Driver 18, OCR tools.

## How it was built (2026-12-22)

- Claude ran unattended inside a **Fedora 45 live session on the VM's own console**, using this
  repo as the guide. The base was `optiplex-3080` (install flow, kernel script), with the desktop
  phases from `xps-9510` and VMware guest integration added.
- part1 (partitioning) and part2 (stage3 + config staging) lived only in the live session's RAM
  and are lost. `gentoo_install_part3_chroot.sh` and its configs were recovered from `/root` on the
  VM. The repo copy has the as-built fixes folded in, so it runs straight through:
  - The first run died at [6.2] because `net-misc/xrdp` / `xorgxrdp` had moved from ::gentoo to
    **GURU**. It was finished with a one-off resume script. The fix is now step [5.3] in part3.
  - The init script check looked for `vmtoolsd`, but open-vm-tools 13 ships it as `vmware-tools`. The fix is [8.1].
- **Lockout**: part3 set random passwords for root and chris, expired them, and wrote them to
  `/root/FIRST-LOGIN-PASSWORDS.txt`, which can only be read once you're logged in. The console output that
  printed them was lost with the live session. Recovered 2026-12-23 with GRUB `init=/bin/bash`
  then `mount -o remount,rw /dev/sda3 /` and `passwd`. A plain `mount -o remount,rw /` fails because fstab's
  `UUID=` can't be resolved without udev. part3 step [4.6] now installs SSH keys from
  `$CONFIGS/authorized_keys` so first access doesn't depend on a password.
- First boot: `first-boot-20261222.log` (all services started, all paravirtual drivers bound).

## Verification (2026-12-23)

| Area | Result |
|------|--------|
| Kernel | 6.18.70-gentoo, 6.18 LTS keyword, `/proc/config.gz` == `/usr/src/linux/.config`, untainted |
| Boot | GRUB EFI + fallback `EFI/Boot/bootx64.efi`, `root=PARTUUID`, fstab UUIDs match `blkid` |
| Paravirtual drivers | PVSCSI, VMXNET3, vmwgfx, VMCI, balloon: all built-in and bound |
| Services | dbus, NetworkManager, elogind, LightDM, sshd, chronyd, cronie, metalog, earlyoom, zram-init, acpid, vmware-tools, xrdp, xrdp-sesman: all started, none crashed |
| Memory | zram 8G zstd swap, THP always, MGLRU on, KSM on (`/etc/local.d/ksm.start`) |
| Time | chrony stratum 3, VMware timesync disabled (no double correction) |
| Portage | profile `23.0/desktop`; `shared/` package.use / accept_keywords / license identical to live; world matches repo; **0 pending updates**; GLSA: not affected |
| Packages | every world atom installed (869 packages); Chrome, Edge, VS Code, gh, node, git, tmux, btop, tesseract, remmina all present |
| User | chris UID 1000 in wheel/audio/video/usb/input/plugdev; `%wheel` sudo |
| dmesg | only the harmless PCIe I/O bridge-window lines (filtered), `rdinit=/init` (no initramfs), and perf counters the hypervisor doesn't expose |

## Findings

| # | Severity | Finding | Fix | State |
|---|----------|---------|-----|-------|
| 1 | **High** | `make.conf` had `-march=cascadelake`, but the vCPU has no AVX-512 VNNI. GCC may emit VNNI and SIGILL. No crash logged yet. | `-march=skylake-avx512` (what `gcc -march=native` resolves to) | Fixed 2026-12-23: repo + live `make.conf`, then `emerge --emptytree --with-bdeps=y --keep-going @world` 10:40–19:10 EST, 840/840 built, 0 failed, `@preserved-rebuild` empty. Afterwards: `update-system.sh verify` clean, no invalid-opcode traps, and the `-march` enables nothing `-march=native` lacks |
| 2 | Medium | xrdp `AllowRootLogin=true`, listening on the whole LAN | `AllowRootLogin=false` in `/etc/xrdp/sesman.ini` | Fixed 2026-12-23 (sesman restarted) |
| 3 | Medium | GURU `auto-sync = no`, so xrdp (network-facing) never updates on `emerge --sync` | `auto-sync = yes` | Fixed 2026-12-23 (repo + live) |
| 4 | Medium | `/root/FIRST-LOGIN-PASSWORDS.txt` (stale, plaintext) still on disk | delete | Fixed 2026-12-23 |
| 5 | Medium | sshd `PermitRootLogin yes` | owner disabling after 2026-12-23 hardening | Owner |
| 6 | Low | Running kernel: `X86_NATIVE_CPU=y` (tied to this host's CPU), no VMware absolute mouse, no vsock, physical-host thermal/RAPL/KVM, r8169 leftover from the 3080 base | `kernel_config.sh` edited | Repo fixed. Live at the **next kernel update** |
| 7 | Low | `/etc/conf.d/hostname="localhost"`; the real name comes from `/etc/hostname` | set it to `vmware-esxi67` | Fixed 2026-12-23 |
| 8 | Low | `/boot/amd-uc.img` (linux-firmware `initramfs` USE) on an Intel guest; `intel-microcode` installed. A guest can't load microcode. | none needed; could drop both | Noted |
| 9 | Low | earlyoom `--avoid` protects sshd/cronie but not Xorg/xrdp/lightdm on a desktop | consider adding them | Noted |
| 10 | Info | 29 unread `eselect news` items | read them | Fixed 2026-12-28: all marked read. Every item from 2018 on is unread on a fresh stage3, and none needs action on this install. One to remember: **GRUB upgrades** (2024-02-01). This VM boots from both `EFI/Gentoo/grubx64.efi` and the fallback `EFI/Boot/bootx64.efi`, so after a GRUB version bump run `grub-install` with and without `--removable`, or the fallback image goes stale against `/boot/grub` modules. Both images are identical today (grub 2.16-r2) |
| 11 | Info | Fedora ISO still attached as `sr0` | disconnect in ESXi | Fixed 2026-12-28 (owner detached it) |
| 12 | Info | `package.env` is a single file; `deploy-portage.sh` expects the `package.env/` directory layout | `tools/migrate-package-env.sh --apply` | Fixed 2026-12-23 (directives identical; `00-notmpfs` in sync) |
| 13 | High | RDP logs in, shows "Configuring remote session", then closes. `startwm.sh` → `xinitrc` → `chooser.sh` picks the session from `XSESSION`, which was unset; `~/.xsession` is never read. The fallback (twm + xterm) isn't installed, so the session exits about a second after login | `XSESSION="Xfce4"` in `/etc/env.d/90xsession` + `env-update`; part3 [11.4b] and `verify-install.sh` now cover it | Fixed 2026-12-23 |
| 14 | **High** | The rebuild reinstalled every package, so portage left 10 `._cfg0000_*` files: `hosts`, `locale.gen`, `lightdm/lightdm.conf`, `xrdp/sesman.ini`, `pam.d/system-auth`, `ssh/sshd_config`, `conf.d/zram-init`, `conf.d/display-manager`, `default/grub`, `default/earlyoom`. Each one is the package's stock default. Merging would set `AllowRootLogin=true`, drop the faillock deny/unlock settings, switch the display manager to `xdm` (no GUI), remove the hostname from `hosts`, and reset zram, GRUB and earlyoom | **Discard all 10, merge none**: `sudo find /etc -name '._cfg0000_*' -print -delete`. Don't let `dispatch-conf`, `etc-update` or `update-system.sh config-update` take them | Fixed 2026-12-28: all 10 deleted, live `sesman.ini`/`system-auth`/`display-manager` confirmed intact; `verify-install.sh` 0 failures, 1 warning (bridge-window dmesg), XSESSION check passes |

### Kernel changes queued in kernel_config.sh

Checked 2026-12-23 against a copy of the running config using `update-system.sh check`'s sandboxed
`make olddefconfig`. Net effect at the next build: `MOUSE_PS2_VMMOUSE`, `VSOCKETS`,
`VMWARE_VMCI_VSOCKETS` on; KVM, DPTF/INT340X, PCH thermal, powerclamp, `AMD_IOMMU`, R8169 off;
`MITIGATION_VMSCAPE` drops with KVM (it protects a KVM host from its guests). Stack protector, retpoline/rethunk and
IBT are unchanged. `CPU_SUP_AMD` stays `=y` because it needs `EXPERT`. After the build, confirm with:

```bash
zcat /proc/config.gz | grep -E 'X86_NATIVE_CPU|MOUSE_PS2_VMMOUSE|VMWARE_VMCI_VSOCKETS|STACKPROTECTOR_STRONG|MITIGATION_RETHUNK'
```

### Rebuilding after the -march fix (finding 1)

Done 2026-12-23: 840 packages in 8.5 hours on 8 vCPU, run detached in tmux so it survived SSH
disconnects. For the next VM that needs it:

```bash
# after /etc/portage/make.conf says the right -march
sudo emerge --emptytree --with-bdeps=y --keep-going @world && sudo emerge @preserved-rebuild
sudo find /etc -name '._cfg0000_*'     # a same-version reinstall drops stock defaults: discard, don't merge
sudo tools/verify-install.sh           # the -march check should pass
```

Rebuilding the kernel isn't needed for this: the kernel was built with `X86_NATIVE_CPU`, so
it already targets `skylake-avx512`.

Backups of every file changed on 2026-12-23 (make.conf, guru.conf, sesman.ini, conf.d/hostname):
`/var/lib/kernel-update/config-backups/vmware-esxi67-hardening-20261223/`. The package.env
migration keeps its own backup (`migrate-package-env.sh --revert`).

## Workloads (2026-12-28)

The VM is a second host for two private court-document automation projects: an attended Tauri 2
desktop app (Rust, WebKitGTK) that checks and files downloaded PDFs, and hourly Python jobs that
read mail, look up a SQL Server database and OCR PDFs into share folders. Copies of their code
(byte-identical to the originals' HEADs, with a Gentoo port commit on top), the environment file,
setup and check scripts, and the go-live steps live on the VM under `~/ai/`, not in this public
repo. Production for the hourly jobs stays on its existing server: this VM doesn't run their cron.

What the VM gained (all in `world` / `package.use` here unless noted):

| Need | Provided by |
|---|---|
| Tauri 2 window | `net-libs/webkit-gtk:4.1` (88 packages with deps, ~2 h on 8 vCPU) |
| PowerShell 7 | `app-shells/pwsh-bin` |
| OCR | tesseract + poppler + ghostscript (already present); `pngquant`, `unpaper`, `jbig2enc` for ocrmypdf |
| Console autologin | LightDM logs the main user in on the console so an hourly desktop-bound job (browser over AT-SPI) survives reboots; the console sits behind the hypervisor login; user in `cron` group (INSTALL_GOTCHAS #12), 2026-12-29 |
| CIFS share mounts | `net-fs/cifs-utils -acl -ads -creds` (the defaults pull in all of samba); three lines in `/etc/fstab` mounted by `netmount` at boot; kernel CIFS module added 2026-12-29 (it was missing, INSTALL_GOTCHAS #11); mounted and DFS links resolving; `cifs-remount` cron retries any that drop; reboot-tested 2026-12-29 |
| ODBC Driver 18 for SQL Server | not packaged: Microsoft's RHEL 9 RPM unpacked to `/opt/microsoft/msodbcsql18`, sha256 checked against the repo metadata, registered with unixODBC; `app-crypt/mit-krb5` for its GSSAPI libs (INSTALL_GOTCHAS #10) |
| Python libraries | a venv in `/opt` on Python 3.13, versions pinned to the production server (not in `world`) |

Checked: every Python suite passes (271 + 27 tests), the Rust app builds offline from vendored
crates and its tests pass (49/49 with OCR hidden; with OCR present three upstream fixtures assume
OCR is absent, see the VM's README), ocrmypdf OCRs a synthetic scan, the ODBC driver loads, and the
window draws in an RDP session with WebKitGTK's defaults.

## Build artifacts

- `harvest/` — `hardware_inventory` and `deep_harvest` logs from the running install, 2026-12-23
- `first-boot-20261222.log` — first boot (LAN address redacted)
- `.config` — the running 6.18.70 config (pre-edit `kernel_config.sh` output)
