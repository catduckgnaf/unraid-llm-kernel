# autokernel: build the LLM kernel on the server, follow Unraid OS updates

A small set of scripts that runs **on the Unraid server**. With it, **Tools → Update OS → reboot** lands on the LLM kernel for the new release. The kernel is built on the server, from that release's own files, the first time it sees them. This is the working prototype for the plugin in [handoff 06](../docs/handoffs/06-unraid-plugin.md).

## Why build on the server

Unraid 7 doesn't publish a fixed download URL for its release zip. Update OS gets a link from Lime's account server for a licensed key. So the only clean place to get Lime's exact inputs for a release is a server that has just staged it. After Update OS, the top of `/boot` holds the new `bzimage`, `bzroot`, `bzmodules`, `bzfirmware` and `bzroot-gui`, and `bzmodules` contains `/usr/src/linux-<ver>-Unraid` (Lime's config, patches and md driver). Nothing from Lime is redistributed.

## What it does

| Script | Runs | Job |
|---|---|---|
| `llm-kernel-follow.sh` | cron every 2 min (`/boot/config/plugins/dynamix/llm-kernel.cron`) | Looks for a complete set in `/boot/vers/llm-*` (or the legacy `/boot/vers/p2p`) whose `bzmodules` matches the release at the top of `/boot` and whose kernel isn't stock. If there is one, it makes sure a syslinux entry with `unraidvers=<set>` exists and is the default. If not, it sets the default to stock **Unraid OS** and, when `auto-build` is on, starts a build. It skips while an update is being unpacked (`/boot/unRAIDServer/` exists) and does nothing at all if `/boot/config/llm-kernel/disabled` exists. It only writes `syslinux.cfg` when something has to change, keeps a backup (`syslinux.cfg.bak-llm-*`, last 5), and sends an Unraid notification. |
| `llm-kernel-build.sh stage\|dryrun` | started by the follower, or by hand | Checks the top-level images against their `.sha256` files, then runs `llm-kernel-inner.sh` in an `ubuntu:24.04` container pinned to NUMA node 1's CPUs (so GPU work on node 0 isn't disturbed). `stage` writes `/boot/vers/llm-<ver>/` atomically (via `.tmp`, then `mv`), with all five images, their `.sha256` files, `manifest.txt`, `kernel_release` and `source_bzmodules.sha256`, then calls the follower. `dryrun` builds only. |
| `llm-kernel-inner.sh` | inside the container | Unpacks Lime's sources from `bzmodules`. Reads the stock kernel's module count and **ZFS version** from the stock `bzroot`. Downloads `linux-<ver>.tar.xz` from kernel.org and checks it against `sha256sums.asc`, and downloads the matching OpenZFS. Applies Lime's patches and md driver, then **our patches from `patches/`**, each of which must apply cleanly:
  - `0001` and `0002`: the Linux 7.5 Intel Xeon P2PDMA commits `24bc5d64ddc2` and `803285675d46`, Skylake-SP to Diamond Rapids;
  - `0003`: the DRM 64-bit mmap range raised to 8 TiB, `6a68105dac4f`.

  It uses Lime's config plus `PCI_P2PDMA`, `DMABUF_MOVE_NOTIFY`, `HSA_AMD_P2P` and `LOCALVERSION=-Unraid-llm`. **Fails if any `=y` or `=m` option of Lime's is lost** (compiler-detected lines excepted). Builds the kernel, modules and ZFS, and checks: kernel release, P2PDMA symbol, md-mod has the Unraid driver, vermagic, module count within ±3 of stock. Then it assembles `bzroot` from the stock one and writes `manifest.txt`. |

## Install

```sh
# on the Unraid server, from a checkout or a copy of this folder
bash autokernel/install.sh          # scripts + cron, auto-build off
bash autokernel/install.sh --auto   # also build automatically after Update OS
```

Needs Docker running, about 20 GB free under `/mnt/cache/kbuild/auto` (set `WORK=` to change it), and about 1.2 GB free on the flash drive for each set.

## Updating Unraid with it

1. Tools → Update OS → 7.x.y, the normal way. Don't reboot yet.
2. Within 2 minutes the follower sees the new release. It sets the boot default to **stock** (so a reboot now is safe) and starts the build. A notification says so.
3. About 15-25 minutes later: "LLM kernel ready for Unraid 7.x.y ... set as the boot default".
4. Reboot. `uname -r` shows `<linux>-Unraid-llm`.

If the build fails you get an alert, the default stays stock, and the follower won't retry that release (delete `/mnt/cache/kbuild/auto/.failed` to retry). Logs are in `/mnt/cache/kbuild/auto/logs/`.

## Turning it off, rolling back

- Stop all automatic changes: `touch /boot/config/llm-kernel/disabled`.
- Boot stock once: pick **Unraid OS** at the syslinux menu.
- Boot stock always: `touch .../disabled`, then set the default back to **Unraid OS** (or restore a `syslinux.cfg.bak-llm-*`).
- Uninstall: `bash autokernel/install.sh --remove`. Sets in `/boot/vers` and their boot entries stay until you delete them.

## NVIDIA

If the stock **nvidia-driver** plugin is installed:
1. The build reads its `driver_version`.
2. If Unraid publishes that version for the release's stock kernel (`unraid/unraid-nvidia-driver`, release tag `<stock uname>`), the build compiles **NVIDIA's open kernel modules** of the same version against the LLM kernel and puts them in `lib/modules/<uname>/kernel/drivers/video/` inside the new `bzroot`.
3. When staging, it downloads the stock package for that version (md5 checked) into the plugin's cache at `/boot/config/plugins/nvidia-driver/packages/<linux ver>/`, removes other versions there, and pins `driver_version` to it.
4. At boot the plugin can't download anything for the custom kernel name, so it installs the cached package (userspace, GSP firmware) and runs `depmod --all` and `modprobe nvidia`, which loads our modules.

`latest*` settings resolve to the newest published version. Set `NO_NVIDIA=1` to build without it. Open modules need a Turing or newer GPU.

## Not covered yet

A web UI, pruning old `/boot/vers/llm-*` sets, and several NVIDIA versions per release. These belong in the plugin, see [handoff 06](../docs/handoffs/06-unraid-plugin.md).
