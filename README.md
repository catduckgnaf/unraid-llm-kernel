# unraid-llm-kernel

Custom Unraid kernels for local LLM servers. Each build is Unraid's own kernel, with the same version, config, patches and md array driver, plus the few changes that multi-GPU inference needs:

- **`CONFIG_PCI_P2PDMA=y` and `CONFIG_DMABUF_MOVE_NOTIFY=y`**, so GPUs can read each other's memory directly. Stock Unraid kernels have both turned off. Without them, Intel's xe driver reports no peer access between Arc cards, and every multi-GPU transfer goes through system RAM.
- **NVIDIA open kernel modules built for the custom kernel**, so an NVIDIA card keeps working next to the Arc cards. The stock nvidia-driver plugin only has packages for stock kernel names.
- **A plugin (planned)** that installs, updates and rolls back the kernel the way the nvidia-driver plugin manages drivers.

Releases follow Unraid's version numbers: the `7.4.1` release is for Unraid 7.4.1. This is a community project. It is not supported or endorsed by Lime Technology.

> **Status (2026-11-30).** `v1.0.0` (Unraid 7.4.0, kernel `6.18.60-Unraid-p2p`) has run on the reference server since 2026-11-19 with two and then three Arc Pro B50s. Its released `bzImage` is byte-identical to the one booted there. Unraid 7.4.1 builds exist only as CI artifacts and are not booted yet. The NVIDIA variant is built but untested, because no NVIDIA card has been installed yet (an NVIDIA L2 is on order). The plugin is not written yet. See [docs/ROADMAP.md](docs/ROADMAP.md).

## Why this exists

Unraid makes a good AI box: a lot of RAM, many PCIe slots, Docker, and storage you already have. But Lime's kernel is built for NAS work, and two settings that multi-GPU inference relies on are off. You can't change kernel options from the Unraid web UI, and a custom kernel breaks every plugin that downloads modules by the exact kernel name. This project builds the kernel, keeps it in step with each Unraid release, and is working toward handling the plugin side.

Use cases:

| Setup | What the kernel changes |
|---|---|
| **2-4 Intel Arc cards, one model split across them** (inferzero `--gpus N`, llama.cpp SYCL, vLLM XPU, OpenVINO) | Level Zero reports peer access, so the cards can exchange data directly. Whether that's *faster* depends on the PCIe links. See [docs/p2pdma.md](docs/p2pdma.md). |
| **Intel Arc plus an NVIDIA card** (for example Arc for the LLM and NVIDIA for vision or image generation) | NVIDIA open modules matching the custom kernel, plus the userspace from the stock nvidia-driver package for the same driver version. |
| **Multiple AMD GPUs with ROCm** (experimental) | `CONFIG_HSA_AMD_P2P=y` on top of P2PDMA. Configuration only; no AMD hardware has been tested. |
| **GPUs passed through to a VM** | P2P inside a guest depends on the *guest's* kernel. See "VMs" in [docs/p2pdma.md](docs/p2pdma.md). The Unraid kernel only has to keep the GPUs available to pass through. |

You don't need this kernel for a single GPU or for one model per card.

**Upstream request:** we've asked Lime Technology to turn on `CONFIG_PCI_P2PDMA` and `CONFIG_DMABUF_MOVE_NOTIFY` in the stock kernel. Against their 7.4.1 config that's a three-line change. If they do it, most users won't need this project's kernel. Please upvote: [Unraid feature request](https://product.unraid.net/p/kernel-enable-config_pci_p2pdma-and-config_dmabuf_move_notify-multi-gpu-peer-access-for-ai-llm-workloads).

## Measured on the reference server

The reference server ("Uranium") has two Xeon Gold 6140 CPUs (Skylake-SP) and 251 GB of RAM. It has three Arc Pro B50s (two on PCIe 3.0 x8 root ports, one on x4) plus an Arc A310, and it boots Unraid in legacy BIOS mode. The model is a 35B-A3B MoE at Q4_K_M, run with inferzero.

| | Stock kernel (sums via host RAM) | P2PDMA kernel (direct) |
|---|---|---|
| `mgpu_probe` peer access | no | yes, both directions |
| 20 KB copy GPU to GPU | 16-28 µs (via host) | 11-14 µs |
| 40 MB copy GPU to GPU | 2.8-2.9 GB/s (via host) | 4.8 GB/s |
| 2 cards, 4K prompt | 1,460 tok/s | 1,490-1,494 tok/s |
| 2 cards, generation | 66.8 tok/s | 63.2-64.2 tok/s |
| 3 cards, 4K prompt / 64K prompt | 1,460-1,478 / 1,217-1,222 tok/s (`ARC_TP_P2P=0`) | 1,521-1,531 / 1,243-1,251 tok/s |
| 3 cards, generation after 64K | 54.7 tok/s | 50.5 tok/s |

On PCIe 3.0, direct copies make prompts 2-4 % faster and generation a little slower, because generation's many small sums mostly wait on latency rather than bandwidth. The bigger reason to have peer access is what it makes possible: options that need it (inferzero's `ARC_TP_DEVSYNC`, which measured +7-10 % on two Pro B70s), and faster links (two B60s on PCIe 4.0 x8 gained 13-17 % on prompts). Sources: [rizagp/inferzero#59](https://github.com/rizagp/inferzero/issues/59), [rizagp/inferzero#107](https://github.com/rizagp/inferzero/pull/107).

## Releases

| Release | Unraid | Kernel release (`uname -r`) | Contents | State |
|---|---|---|---|---|
| [`v1.0.0`](https://github.com/catduckgnaf/unraid-llm-kernel/releases/tag/v1.0.0) | 7.4.0 | `6.18.60-Unraid-p2p`, `6.18.60-Unraid-p2p-nvidia580.196.07` | bzImage + modules (md-mod, ZFS/SPL 2.4.4, NVIDIA open 580.196.07 in the nvidia flavor) | Intel flavor booted on the reference server for 11 days; NVIDIA flavor not booted |
| `7.4.1` (planned) | 7.4.1 | `6.18.64-Unraid-llm` | one kernel + ZFS, plus separate NVIDIA module packs per driver version | CI artifacts only; see [handoff 02](docs/handoffs/02-kernel-7.4.1.md) |

Starting with 7.4.1, releases are tagged with the Unraid version. `uname -r` can't be just `7.4.1`: it has to begin with the Linux version for module tools and plugins to work, so the kernel release is `<linux>-Unraid-llm`. See [docs/ROADMAP.md](docs/ROADMAP.md#naming).

No stock `bzroot` or complete Unraid boot image is distributed. You build `bzroot` on your own server from your stock one. The project only publishes the GPL kernel, the open-source modules and the scripts.

## Install

**Recommended: [autokernel](autokernel/README.md).** It builds the kernel on the server from the release you just installed with Update OS, stages it alongside stock, and switches the boot default. Below is the manual method it automates.

### Manual

Read [INSTALL.md](INSTALL.md) (v1.0.0) and [docs/unraid-kernel-internals.md](docs/unraid-kernel-internals.md) first. The safe method, used on the reference server:

1. Put the custom `bzimage`, a locally assembled `bzroot`, and copies of the stock `bzfirmware`, `bzmodules` and `bzroot-gui` in `/boot/vers/<name>/`. Give each file a `.sha256` file.
2. Add a syslinux entry with `kernel /vers/<name>/bzimage`, `append initrd=/vers/<name>/bzroot ... unraidvers=<name>`. Unraid's `rc.S` then checks and mounts everything from that folder.
3. Keep the stock "Unraid OS" entry. Boot the new entry once from the console before making it the default.
4. Before every Unraid OS update, switch the default back to stock. The custom kernel only matches the Unraid release it was built for.

## Building

GitHub's standard `ubuntu-latest` runners build a full Unraid kernel and its modules in about 40-45 minutes per variant (see the `Reproducible Unraid 7.4.0 kernel build` and `Experimental Unraid 7.4.1 kernel build` workflows). The scripts are in [`build/`](build/). The inputs, hashes and provenance are in [BUILD.md](BUILD.md).

## Repository map

| Path | What |
|---|---|
| [docs/ROADMAP.md](docs/ROADMAP.md) | Scope, decisions, release plan, PR order |
| [docs/handoffs/](docs/handoffs/) | Self-contained task briefs: point an agent or a person at one and it has what it needs |
| [docs/unraid-kernel-internals.md](docs/unraid-kernel-internals.md) | How Unraid boots and where the kernel, modules and firmware live, plus what a custom kernel has to match |
| [docs/p2pdma.md](docs/p2pdma.md) | P2PDMA explained, how to check it, topology, VMs, measured results, Linux 7.5 changes |
| [docs/upstream-triage.md](docs/upstream-triage.md) | Decisions on upstream alerts (issues #7-#12) and on the Linux 7.5 P2PDMA patches |
| [AGENTS.md](AGENTS.md) | Rules and orientation for LLM agents working here |
| [BUILD.md](BUILD.md), [INSTALL.md](INSTALL.md), [CHECKSUMS.md](CHECKSUMS.md), [LICENSES.md](LICENSES.md) | v1.0.0 (7.4.0) build, install, checksum and license notes |
| [UNRAID-7.4.1-P2P-BACKPORT.md](UNRAID-7.4.1-P2P-BACKPORT.md) | The experimental 7.4.1 patch set as it stands |
| [UPSTREAM_WATCH.md](UPSTREAM_WATCH.md), `scripts/`, `watch-config.json` | Daily upstream alert workflow |
| `build/` | Configs, Unraid patches, md sources, build and bzroot assembly scripts |
| [autokernel/](autokernel/README.md) | On-server build that follows Unraid OS updates: Update OS, then reboot, lands on the LLM kernel (P2PDMA, Linux 7.5 Xeon patches, ZFS, NVIDIA open modules) |
| `plugin/` | Read-only compatibility checker (start of the plugin) |

## Safety

- A kernel that doesn't match your Unraid release can leave the server unbootable or the array unable to start. Keep the stock boot entry, a flash backup, and console or IPMI access.
- `CONFIG_PCI_P2PDMA=y` changes `struct pci_dev`. Never load out-of-tree modules built for the stock kernel into this one. The separate kernel release name exists to make that impossible by accident.
- P2P support in the kernel doesn't guarantee that a given GPU, driver, slot topology or application will use it.
- Provided without warranty. Each component keeps its own license; see [LICENSES.md](LICENSES.md).
