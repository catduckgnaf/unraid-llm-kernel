# How Unraid boots, and what a custom kernel has to match

These notes were gathered on the reference server running Unraid 7.4.0 (stock `6.18.60-Unraid` and this project's `6.18.60-Unraid-p2p`), from `/etc/rc.d/rc.S`, the boot files, and the stock nvidia-driver plugin. Where Unraid 7.4.1 differs, it says so. Anything marked **(verify)** hasn't been checked on 7.4.1 yet.

## 1. The flash drive

Unraid boots from a USB flash drive mounted at `/boot`. The OS itself is a handful of image files at the top of that drive:

| File | What it is | Mounted as |
|---|---|---|
| `bzimage` | The Linux kernel (x86 bzImage). Lowercase on the flash drive. | Loaded by syslinux |
| `bzroot` | The initramfs: an **uncompressed early cpio** (CPU microcode) followed by a **compressed main cpio** (zstd on 7.4.0) holding the whole root filesystem, **including `/lib/modules/<uname>`**. | Unpacked into RAM as `/` (rootfs, read-write) |
| `bzroot-gui` | A small extra initramfs that changes `/etc/inittab` to start the local GUI. | Used only by the "GUI Mode" entries |
| `bzmodules` | A squashfs image of `/usr`. Despite the name it holds `/usr`, including **`/usr/src/linux-<ver>-Unraid/`** with Lime's kernel config, patches and md driver sources. | `/usr` (squashfs, with an overlay on top so it can be written) |
| `bzfirmware` | A squashfs image of `/lib/firmware`. | `/lib/firmware` (squashfs, with an overlay on top) |
| `*.sha256` | One file per image, 64 hex characters plus a newline. `rc.S` checks them at every boot. | |
| `changes.txt` | The release notes header (`# Version 7.4.0 2026-11-09`). | |
| `previous/` | The *previous* release's files, written when you update. Used by "Restore previous" in the web UI. | |
| `syslinux/syslinux.cfg` | The boot menu. | |
| `EFI/boot/` | UEFI syslinux (`bootx64.efi`, `ldlinux.e64`, ...). Renaming it to `EFI-` turns UEFI boot off. | |
| `config/` | All settings, plugins (`config/plugins/*.plg`), docker templates, and the license key. | |

The comment in `rc.S` says `bzroot` is "sans /lib/modules" and `bzimage` is "kernel and /lib/modules". **That comment is wrong for 7.4.0.** Unpacking `bzroot` (with `unmkinitramfs` or `cpio`) shows `/lib/modules/6.18.60-Unraid/` inside the main cpio. This project's v1.0.0 relies on that: it replaces exactly that directory.

### Layout of `bzroot` (7.4.0)

```
bytes 0 .. 18,014,207      early cpio, uncompressed (kernel/x86/microcode/*.bin)
bytes 18,014,208 .. end    main cpio, newc format, zstd compressed
                           /lib/modules/6.18.60-Unraid/...   (1,313 modules, xz compressed .ko.xz)
                           /lib/modules/.../extra/{zfs,spl}.ko.xz
                           /lib/modules/.../kernel/drivers/md/md-mod.ko.xz   (Unraid's md driver)
                           everything else in /, except /usr and /lib/firmware
```

The early cpio's length changes whenever the microcode changes. Find the split point by walking the newc headers to the `TRAILER!!!` entry, then skipping any zero padding until the next compression magic. Don't hard-code it. `build/assemble-local-bzroot.sh` already does this, and refuses early archives that contain links. The main archive's compression may change between releases, so detect it from the magic bytes (zstd `28 b5 2f fd`, xz `fd 37 7a 58`, gzip `1f 8b`).

To rebuild a `bzroot` for a custom kernel:
1. Keep the early cpio's bytes unchanged.
2. Unpack the main cpio as root, preserving owners, modes and device nodes.
3. Remove `lib/modules/<stock uname>` and add `lib/modules/<custom uname>`. Point its `build` symlink at `/usr/src/linux-<ver>-Unraid`, then run `depmod -b <root> <custom uname>`.
4. Repack with `find . | cpio -o -H newc -0` (null-separated names) and compress with the same compressor. The reference build used `zstd -19`.
5. Concatenate early + main, then write `bzroot.sha256`.

## 2. Boot sequence

1. **syslinux** reads `/boot/syslinux/syslinux.cfg`, shows the menu for `timeout 50` (5 seconds), then boots the `menu default` entry. Stock entries:
   ```
   label Unraid OS
     menu default
     kernel /bzimage
     append initrd=/bzroot pci=realloc=off
   ```
   `pci=realloc=off` was already on the reference server's stock entry. Keep whatever kernel parameters your stock entry has.
2. The **kernel** unpacks `bzroot` into RAM and runs `/init`, and then `/etc/rc.d/rc.S`.
3. **`rc.S` reads Unraid's own kernel parameters**: `unraidlabel=`, `unraiduuid=`, `unraidvers=`, `unraidboot=`, `root=`, and `unraidsafemode`.
4. **`unraidvers=<name>` picks which folder the rest of the boot uses**:
   ```sh
   [[ -z "$VERS" ]] && BRANCH="boot" || BRANCH="boot/vers/$VERS"
   bzcheck "$BRANCH" bzimage; bzcheck "$BRANCH" bzroot; bzcheck "$BRANCH" bzfirmware
   bzcheck "$BRANCH" bzmodules; bzcheck "$BRANCH" bzroot-gui
   bzmount "$BRANCH" bzmodules usr          # or copies it to RAM first if /boot/config/fastusr exists
   bzmount "$BRANCH" bzfirmware lib/firmware
   ```
   `bzcheck` stops the boot (`abort "... checksum error"`) if a file or its `.sha256` is missing or doesn't match, unless `/boot/config/skipbzcheck` exists. **All five files and all five `.sha256` files must be in the folder**, even ones this boot doesn't use, such as `bzroot-gui`.
5. `bzmount` mounts the squashfs read-only and puts an overlayfs on top (`/var/local/overlay/<dir>`), so `/usr` and `/lib/firmware` can be written for the rest of the boot. Plugins rely on this to install packages and firmware. `/lib/modules` lives in the rootfs in RAM, so it can always be written: a plugin can add modules and run `depmod` at any time.
6. Then `emhttpd` starts, plugins are installed from `/boot/config/plugins/*.plg` (alphabetically, **(verify)** the exact order), the array starts, then Docker and VMs.

**This is how custom kernels should be installed.** Put a complete set (custom `bzimage`, rebuilt `bzroot`, stock `bzmodules`, `bzfirmware`, `bzroot-gui`, and all five `.sha256` files) in `/boot/vers/<name>/`, and add a syslinux entry with `unraidvers=<name>`. The stock files at the top of `/boot` are never touched, so picking "Unraid OS" at the menu is a complete rollback. The reference server has booted this way since 2026-11-19:

```
label Unraid OS P2P kernel (6.18.60-Unraid-p2p)
  menu default
  kernel /vers/p2p/bzimage
  append initrd=/vers/p2p/bzroot pci=realloc=off unraidvers=p2p
```

### How Unraid OS updates interact with this

- **Tools → Update OS** moves the current top-level files to `/boot/previous/` and writes the new release to the top of `/boot`. It doesn't know about `/boot/vers/*` and doesn't change `syslinux.cfg` entries it didn't create **(verify on 7.4.1)**.
- If the custom entry is still the default after an update, the next boot loads the **old** release, all of it, from `/boot/vers/<name>`, while the web UI expects the new one. Plugins that key on the version (nvidia-driver, ZFS master and others) may then get confused. **Always switch the default back to stock before an OS update**, boot stock once, then install a custom kernel built for the new release. The plugin will enforce this (see [handoff 06](handoffs/06-unraid-plugin.md)).
- `unraidvers=` is also what Unraid itself uses for "previous version" boots, so the mechanism is official, not a hack.

## 3. What a custom kernel has to match

| Thing | Rule | Why |
|---|---|---|
| Linux version | Exactly Unraid's (7.4.0: 6.18.60; 7.4.1: 6.18.64) | Userspace in `bzroot` and `bzmodules` was built for it. ZFS userspace has to match the ZFS module. |
| Config | Lime's config with as few changes as possible (`P2PDMA`, `DMABUF_MOVE_NOTIFY`, `HSA_AMD_P2P`, `LOCALVERSION`), then `make olddefconfig`, and diff the result | Unraid turns some drivers into built-ins between releases (7.4.1 builds more storage controller drivers in). Anything Lime builds in must stay built in. |
| Unraid patches | All of them, from `/usr/src/linux-<ver>-Unraid/*.patch` (10 on 7.4.0) | The md driver hooks, ACS override, NVMe and UAS quirks, and so on |
| md driver | `drivers/md/md_unraid.c`, `md_unraid.h`, `unraid.c` from `/usr/src/.../drivers/md/`, with `CONFIG_MD_UNRAID=y` inside `md-mod.ko` | Without it the array doesn't start. Check after building: `modinfo md-mod` and the `unraidd` / `unraid_sync` symbols. |
| ZFS/SPL | Same OpenZFS version as Unraid ships (7.4.0 and 7.4.1: 2.4.4), built against the custom tree, into `extra/` | Unraid's ZFS userspace is in `bzmodules` and must match. Unraid loads zfs even with no pools. |
| Kernel release name | Different from stock: `<ver>-Unraid-<suffix>` | See below |
| Module compression | xz (`CONFIG_MODULE_COMPRESS_XZ=y`, `_ALL=y`) | Matches stock. depmod and modprobe expect `.ko.xz`. |
| Module signing / modversions | Off in Lime's config (`MODULE_SIG` and `MODVERSIONS` not set) | So vermagic, the first word of which is the kernel release, is the only thing that ties modules to a kernel |
| Compiler | Ideally the same compiler. Lime used GCC 16.2.0 for 7.4.0. The reference v1.0.0 build used Ubuntu 24.04's GCC 13.3. | Harmless for the kernel itself, since only compiler-detected config lines differ. Out-of-tree modules have to be built with the same toolchain as the kernel they're for. |

### Why the kernel release name has to change

Turning on `CONFIG_PCI_P2PDMA` adds a field (`p2pdma`) to `struct pci_dev`. Lime turns off modversions and signing, so a module built for stock `6.18.60-Unraid` would still load into a P2P kernel with the **same** name, and then use the wrong struct offsets. Any out-of-tree module that touches `struct pci_dev` (NVIDIA, DVB, and others) would corrupt memory. A different name (`-Unraid-p2p`, and `-Unraid-llm` from 7.4.1) makes those plugins fail to find a package and do nothing, which is the safe failure.

Side effects of the new name:
- `uname -r` no longer matches the plugin release tags they download from (nvidia-driver: `https://github.com/unraid/unraid-nvidia-driver/releases/download/<uname -r>/`). They'll log that a download failed. The DVB and NVIDIA plugins load nothing.
- Anything that parses `uname -r` exactly, such as Fix Common Problems or third-party driver plugins, may warn.

## 4. Where Lime's kernel sources are

| Source | Contents | Use |
|---|---|---|
| `/usr/src/linux-<ver>-Unraid/` on a running server (from `bzmodules`) | `config`, `*.patch`, `drivers/md/*`, `System.map`, `COPYING` | The authoritative inputs for a server of that version. v1.0.0 was built from these. |
| The official release zip (`unRAIDServer-<ver>-x86_64.zip`), which contains `bzmodules` | Same as above, without needing a server on that version | CI can fetch the zip and `unsquashfs` the `usr/src` tree. **(verify)** the stable download URL and whether Lime publishes a checksum for it. Don't commit the zip or `bzroot`. |
| `ich777/unraid_kernel` GitHub releases (`linux-6.18.64-Unraid.tar.xz` plus `.sha256`) | A kernel tree with Unraid's patches applied and a `.config` | Easiest input for CI, and what the experimental 7.4.1 builds use. **But its `.config` reports GCC 14.2.0, while Lime's 7.4.0 config reported GCC 16.2.0.** Diff it against the official `bzmodules` config before trusting it. |

## 5. GPU plugins and module packages

### nvidia-driver (by Lime, originally ich777)

- `/boot/config/plugins/nvidia-driver.plg`, settings in `/boot/config/plugins/nvidia-driver/settings.cfg` (`driver_version=580.196.07`, or `latest`, `latest_prb`, `latest_nfb`, `latest_nos`).
- At boot: `KERNEL_V=$(uname -r)`, then it looks up the GitHub release tagged `$KERNEL_V` in `unraid/unraid-nvidia-driver`, picks `nvidia-<drv>-<uname>-1.txz` (proprietary-module flavor) or `nvos-<drv>-<uname>-1.txz` (open modules, `latest_nos`), downloads it and its `.md5` to `/boot/config/plugins/nvidia-driver/packages/${KERNEL_V%%-*}/`, then runs `installpkg`.
- **The local package folder is keyed on the Linux version only** (`${KERNEL_V%%-*}` = `6.18.64`). A custom `6.18.64-Unraid-llm` kernel and stock `6.18.64-Unraid` share that folder, and the plugin installs whatever package it finds there. The plugin design has to handle this. See [handoff 03](handoffs/03-nvidia-module-packs.md).
- Package contents (`nvidia-580.196.07-6.18.60-Unraid-1.txz`, 390 MB): userspace in `usr/lib64` and `usr/bin` (including libnvidia-container), GSP firmware in `lib/firmware/nvidia/<drv>/gsp_*.bin`, and five modules in `lib/modules/<stock uname>/kernel/drivers/video/` (`nvidia`, `nvidia-uvm`, `nvidia-modeset`, `nvidia-drm`, `nvidia-peermem`).
- Packages published for 6.18.64-Unraid (Unraid 7.4.1) as of 2026-11-30: `nvidia-` 580.196.07, 595.45.04, 595.112.13, 615.78.08, 620.70.06, 620.73.04; `nvos-` 620.70.06.

### intel-gpu-top, gpustat, dvb-driver

`intel-gpu-top` and `gpustat` are userspace tools and don't care about the kernel name. `dvb-driver` downloads modules per `uname -r`, like the nvidia plugin, so it loads nothing on a custom kernel. That's harmless if no DVB card is in use.

## 6. Checking a running custom kernel

```sh
uname -r                                          # 6.18.60-Unraid-p2p
cat /proc/cmdline                                 # ... unraidvers=p2p
zcat /proc/config.gz 2>/dev/null | grep P2PDMA    # Unraid may not expose config.gz; then:
grep -c ' pci_p2pdma_add_resource$' /proc/kallsyms   # 1 = P2PDMA built in, 0 = not
lsmod | grep -E '^(md_mod|zfs|xe|i915) '
mdcmd status | grep mdState                       # STARTED
ls /dev/dri/by-path/                              # one card + render node per GPU
```

Stock kernels have a few symbols with "p2pdma" in their names even when it's off (`dma_pci_p2pdma_supported`, `nvme_pci_supports_pci_p2pdma`). Check for `pci_p2pdma_add_resource` specifically.

## 7. Recovery

- At the syslinux menu, pick "Unraid OS". The stock files at the top of `/boot` are untouched.
- No console? Put the flash drive in another computer and restore `syslinux/syslinux.cfg` from its backup (the reference server keeps `syslinux.cfg.bak-<date>-<reason>`), or delete the `menu default` line from the custom entry.
- A boot that stops at "checksum error" means a `.sha256` file in `/boot/vers/<name>/` is wrong or missing. Recompute it, or boot stock.
