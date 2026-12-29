# vmware-esxi67 — Install Gotchas

Lessons from the first VMware ESXi 6.7 guest (2026-12-22/23). See `shared/INSTALL_GOTCHAS.md`
#39–#40 for the parts that apply to every machine.

## 1. -march comes from the guest's CPU flags, not the host CPU's name
The host is a Xeon Gold 6240 (Cascade Lake), so the build chose `-march=cascadelake`. ESXi does
not pass AVX-512 VNNI to the guest, so that flag lets GCC emit instructions the vCPU lacks.
Check inside the guest: `gcc -march=native -Q --help=target | grep -- '-march='` resolves to
`skylake-avx512` here. `verify-install.sh` now warns on any such mismatch, on every machine.
If the VM is moved to another host, re-check: the EVC baseline decides what the guest sees.

## 2. xrdp / xorgxrdp live in GURU now
They were dropped from ::gentoo, so part3 died at the world install [6.2]. part3 step [5.3]
installs git and enables `guru.conf` before the world install. Keep `auto-sync = yes`: xrdp is
network-facing, and with `auto-sync = no` it never gets updates.

## 3. open-vm-tools 13: init script is `vmware-tools`, and two USE flags are required
- The service is `/etc/init.d/vmware-tools` (it runs `vmtoolsd -b`), not `vmtoolsd`.
- `-vgauth`: xmlsec1 1.3.9+ removed `xmlSecCryptoDLLoadLibrary`, so vgauth fails to build
  (13.0.10-r1 and 13.1.0). Only vSphere SSO guest auth is lost.
- `-resolutionkms`: otherwise the ebuild forces Mesa/libdrm `-video_cards_vmware`, which kills svga GL.
- 13.1.0 needs `~amd64` (`package.accept_keywords`).

## 4. Every boot-path driver must be built in
No initramfs: `VMWARE_PVSCSI=y` (root disk), `VMXNET3=y`, `DRM_VMWGFX=y`, `EXT4_FS=y`,
`VFAT_FS=y`. PVSCSI also needs `SCSI_LOWLEVEL` enabled first, or `scripts/config` sets it
and `olddefconfig` silently drops it.

## 5. The ESXi console mouse needs `MOUSE_PS2_VMMOUSE`
This VM has no USB controller, so there's no USB tablet. Without the VMware PS/2 absolute-pointer
driver the console pointer is relative and drifts. RDP is unaffected.

## 6. Unattended builds: get credentials and SSH keys off the box before it reboots
The build ran from a live ISO on the VM's own console. Its random first-login passwords were
printed there and saved only inside the target's `/root`, so they were lost when the live
session ended. Put public keys in `$CONFIGS/authorized_keys` (part3 [4.6]). If you're already
locked out, see #7.

## 7. Password reset without a live ISO: GRUB init=/bin/bash
At the GRUB menu press `e`, append `init=/bin/bash` to the `linux` line, then Ctrl-X. Then run:
```
mount -o remount,rw /dev/sda3 /     # name the device: no udev, so fstab UUID= won't resolve
passwd chris; passwd root; sync; reboot -f
```
pam_faillock is relaxed to 10 attempts / 5 minutes (part3 [4.7]). OpenSSH 10's per-source
penalty briefly refuses connections after repeated failed logins; it clears within a minute.

## 8. Harmless boot noise
- `bridge window [io size 0x1000]: failed to assign`: 32 virtual PCIe root ports exhaust I/O space.
- `CPUID marked event ... unavailable`: the hypervisor hides perf counters.
- `intel_powerclamp: CPU does not support MWAIT`: gone once `kernel_config.sh` drops powerclamp.
- `sd 0:0:0:0: [sda] Assuming drive cache: write through`: normal for a virtual disk.

## 9. xrdp session closes right after login: set XSESSION, not ~/.xsession
Gentoo's `/etc/xrdp/startwm.sh` sources `/etc/X11/xinit/xinitrc`, which asks
`/etc/X11/chooser.sh` for the session named by `XSESSION`. It never reads `~/.xsession`. With
`XSESSION` unset it falls back to twm + xterm, and with neither installed the session exits about
a second after login: the client shows "Configuring remote session" and then disconnects.
`~/.xorgxrdp.10.log` ends in `Server terminated successfully (0)` with no error. Fix:
```
echo 'XSESSION="Xfce4"' > /etc/env.d/90xsession && env-update
```
LightDM is unaffected because it reads `.desktop` session files instead.

## 10. Microsoft ODBC Driver 18 for SQL Server on Gentoo
There's no ebuild. Take Microsoft's RHEL 9 package and unpack it; it runs as is on Gentoo:
```
B=https://packages.microsoft.com/rhel/9/prod
curl -fsSLO $B/Packages/m/msodbcsql18-<ver>.x86_64.rpm     # check its sha256 against $B/repodata primary.xml
bsdtar -xf msodbcsql18-*.rpm && cp -a opt/microsoft/msodbcsql18 /opt/microsoft/
odbcinst -i -d -f /opt/microsoft/msodbcsql18/etc/odbcinst.ini
```
`ldd` on its `.so` shows `libkrb5.so.3` / `libgssapi_krb5.so.2` missing until `app-crypt/mit-krb5` is
installed, even when you never use Kerberos. A test that proves it loads without touching a real server:
connect to `SERVER=127.0.0.1,1`; a `[Microsoft][ODBC Driver 18 for SQL Server]Login timeout expired`
error means the driver loaded (a missing one says `Can't open lib`).

## 11. cifs-utils pulls in all of samba
`net-fs/cifs-utils` defaults to `acl ads`, which need `net-fs/samba` (dozens of packages). A mount with
a credentials file needs neither: `net-fs/cifs-utils -acl -ads -creds`. Under OpenRC, drop systemd's
`x-systemd.automount` from fstab lines copied off a systemd server; `_netdev` entries are mounted by
`netmount` at boot (drop `noauto` once the credentials file exists, or they are never mounted).

cifs-utils is only the userspace half: the first build of this kernel left `CONFIG_CIFS` unset, so
`mount.cifs` failed with no `cifs` in `/proc/filesystems`. When the running kernel's build tree is
still intact (same `.config`, `vmlinux`, `Module.symvers`) and modversions and module signing are
off, CIFS can be added without a reboot: `scripts/config --module CIFS` (plus sub-options),
`make olddefconfig`, check that the diff touches only CIFS/SMBFS/NLS_UCS2_UTILS (all `=m` or
CIFS sub-options), `make modules`, compare each new module's `vermagic` with an installed one,
`install -D` only the new `.ko` files (`cifs`, `cifs_md4`, `nls_ucs2_utils`), `depmod -a`. Its
dependencies (NETFS_SUPPORT, ASN1, CRYPTO_LIB_ARC4, AES-GCM/CCM, KEYS, DNS_RESOLVER) were already
built in. Put the same lines in `kernel_config.sh` so the next kernel keeps it.

Boot and recovery: Gentoo's NetworkManager service stays inactive until `nm-online` sees a connection
(`/etc/NetworkManager/dispatcher.d/10-openrc-status` then starts it), and `netmount` has `rc_need="net"`,
so the mounts wait for the network on their own. What OpenRC lacks is a retry: a share that fails at boot
(file server down) stays unmounted. `cifs-remount` (this directory, installed to `/usr/local/sbin`, run
every 5 minutes by `cifs-remount.cron` in `/etc/cron.d`) mounts any fstab CIFS line that is not mounted and
logs it. A share that drops while mounted reconnects by itself (CIFS `soft` default). Reboot-tested 2026-12-29:
all three shares mounted by `netmount` with no login, and an unmounted share came back on the next pass.

## 12. A cron job that needs a desktop (AT-SPI, a real browser): console autologin and the `cron` group
A job that drives a browser over the accessibility bus needs a running X session with its own D-Bus
session bus; an RDP session is gone after a reboot or logout, and a bare `dbus-run-session` breaks the
browser's network detection. On this VM LightDM logs the user in on the console (`autologin-user=`,
`autologin-user-timeout=0`, `autologin-session=xfce` under `[Seat:*]`; Gentoo's `lightdm-autologin` PAM file
needs no extra group). The console is only reachable through the hypervisor's own login. The job's wrapper
reads `DISPLAY`, `XAUTHORITY` and `DBUS_SESSION_BUS_ADDRESS` from that session's `xfce4-session` (preferring
`:0` over an RDP display). Restarting `display-manager` applies it without touching xrdp sessions.
Gentoo's cronie keeps user crontabs under `/var/spool/cron` (`root:cron 0750`), so `crontab` fails with
"'/var/spool/cron/crontabs' is not a directory" until the user is in the `cron` group (`gpasswd -a <user> cron`,
then a new login).

