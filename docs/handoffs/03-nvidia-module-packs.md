# 03: NVIDIA open-module packs

## Goal

For each NVIDIA driver version that Unraid publishes for 6.18.64, attach a pack to release `7.4.1` containing the five NVIDIA **open** kernel modules built for `6.18.64-Unraid-llm`. Write down exactly how a server gets matching userspace without this project redistributing it.

## Context

- The stock `nvidia-driver` plugin looks up GitHub release `unraid/unraid-nvidia-driver` tagged with `uname -r`. On a custom kernel that release doesn't exist, so the plugin can't download anything.
- Its local cache is `/boot/config/plugins/nvidia-driver/packages/${KERNEL_V%%-*}/`, which is `6.18.64/` for **both** `6.18.64-Unraid` and `6.18.64-Unraid-llm`. If a package is already there, the plugin installs it at boot whatever the kernel.
- A stock package (`nvidia-<drv>-6.18.64-Unraid-1.txz` or `nvos-...`) contains userspace (`usr/lib64`, `usr/bin`, libnvidia-container), GSP firmware (`lib/firmware/nvidia/<drv>/`) and modules in `lib/modules/6.18.64-Unraid/kernel/drivers/video/{nvidia,nvidia-uvm,nvidia-modeset,nvidia-drm,nvidia-peermem}.ko`. Those modules land in the stock kernel's folder, so on our kernel they're ignored.
- **Design: overlay.** Let the stock package install userspace and firmware. Then install our modules for the same driver version into `/lib/modules/6.18.64-Unraid-llm/kernel/drivers/video/`, run `depmod`, and `modprobe nvidia`. The module version must equal the userspace version exactly.
- Versions for 6.18.64 (2026-11-30): `nvidia-` 580.196.07, 595.45.04, 595.112.13, 615.78.08, 620.70.06, 620.73.04; `nvos-` 620.70.06.
- Hardware: an **NVIDIA L2** is coming for the reference server. L-series cards are Ada generation, so open modules are supported. Confirm with `lspci -nn` when it arrives.

## Steps

1. In the release workflow from handoff 02, add a matrix job per driver version. It downloads `https://github.com/NVIDIA/open-gpu-kernel-modules/archive/refs/tags/<ver>.tar.gz`, checks its SHA-256 (record it in the manifest), and builds against the kernel tree from the same run (`make modules SYSSRC=$KSRC SYSOUT=$KSRC -j$(nproc)`). Reuse the kernel build output: upload the prepared tree (`.config`, `Module.symvers`, `include/generated`, `scripts`, `arch/x86/include/generated`) as an artifact, or build both in the same job.
2. Check that all five modules are present, `modinfo -F version` equals `<ver>`, and the first word of `vermagic` is `6.18.64-Unraid-llm`. Strip them and xz-compress them.
3. Package `nvidia-open-<ver>-6.18.64-Unraid-llm.tar.xz`, rooted at `lib/modules/6.18.64-Unraid-llm/kernel/drivers/video/`, with NVIDIA's `COPYING` (MIT/GPLv2) inside. Add it to `SHA256SUMS` and the manifest.
4. Write `docs/nvidia.md`:
   - **Manual install:** set the stock plugin's `driver_version` to the same version, let it download the stock package *while booted on stock*, boot the custom kernel, extract the pack to `/`, run `depmod -a`, `modprobe nvidia`, then `nvidia-smi`.
   - The shared-cache trap, and why the stock plugin must keep exactly one package version in `packages/6.18.64/`.
   - GSP firmware comes from the stock package (`lib/firmware/nvidia/<ver>/`). Open modules need GSP on Turing and newer.
   - P2P on NVIDIA (`nvidia-peermem`, GPUDirect) needs two NVIDIA GPUs with P2P allowed by the driver. A single L2 doesn't use it. NVIDIA-to-Arc P2P isn't a supported path.
5. Update [../upstream-triage.md](../upstream-triage.md) (#8) and close issue #8 once the packs are published.

## Checks

- One pack per listed version, all from one workflow run.
- `modinfo` checks pass in CI.
- On the reference server (through handoff 04, owner present): `nvidia-smi` shows the L2 with driver `<ver>`, and a CUDA container (`--runtime=nvidia` or `--gpus all`) runs `nvidia-smi` and a small CUDA sample.

## Done when

Packs are attached to `7.4.1`, `docs/nvidia.md` exists, and the L2 works on the custom kernel with at least one driver version (620.70.06 first).

## Don'ts

Don't redistribute NVIDIA userspace, firmware or `.run` installers. Don't build proprietary (closed) modules. Don't change the stock plugin's files; the plugin in handoff 06 handles the integration.
