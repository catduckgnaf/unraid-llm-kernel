# Roadmap and scope

Last reviewed 2026-11-30.

## Goal

Give Unraid users who run local LLMs a kernel that turns on what multi-GPU inference needs, starting with PCI P2PDMA. Keep it locked to each Unraid release, and manage it with a plugin as dependable as the stock nvidia-driver plugin: install, update, roll back, and refuse when anything doesn't match.

## Scope

**In scope:**
- Kernels for each Unraid **stable** release, built in GitHub Actions from verified Lime inputs, published as GitHub Releases tagged with the Unraid version.
- P2PDMA and the minimum related changes (see [upstream-triage.md](upstream-triage.md)).
- ZFS/SPL and the Unraid md driver rebuilt for each kernel.
- NVIDIA open kernel module packs for the driver versions Unraid publishes for that kernel.
- A plugin, installed from a `.plg` URL and later through Community Applications, that does the boot-folder install described in [unraid-kernel-internals.md](unraid-kernel-internals.md) and NVIDIA integration.
- Docs: how Unraid boots, P2P, measured results, recovery.

**Out of scope (for now):**
- Redistributing Lime's `bzroot`, `bzmodules`, `bzfirmware` or release zip. Users assemble locally.
- Redistributing NVIDIA's proprietary userspace or firmware. They come from the stock nvidia-driver package.
- Kernels ahead of Unraid's version, or Unraid preview releases (add later if wanted).
- Backporting the Linux 7.5 ACS/ATS routing rework.
- Inference software itself. inferzero lives upstream at `rizagp/inferzero`, and its docs don't link here by the maintainer's choice.

## Naming

| Thing | Format | Example |
|---|---|---|
| Git tag / GitHub Release | `<unraid version>` (rebuild: `<unraid version>-<n>`) | `7.4.1`, `7.4.1-2` |
| Kernel release (`uname -r`) | `<linux version>-Unraid-llm` | `6.18.64-Unraid-llm` |
| Kernel asset | `bzimage-<unraid>-<uname>` | `bzimage-7.4.1-6.18.64-Unraid-llm` |
| Module tree asset | `modules-<unraid>-<uname>.tar.xz` (includes zfs, spl, md-mod) | |
| NVIDIA pack asset | `nvidia-open-<driver>-<uname>.tar.xz` | `nvidia-open-620.70.06-6.18.64-Unraid-llm.tar.xz` |
| Checksums / manifest | `SHA256SUMS`, `manifest.json` (inputs, hashes, versions) | |

`uname -r` can't be just `7.4.1`. depmod, modprobe and every module package key on it, and it has to start with the Linux version. The Unraid version goes in the tag and asset names. The `-Unraid-llm` suffix replaces `-Unraid-p2p`, so 7.4.1 is the first release under the new name. v1.0.0 (7.4.0) stays as it is.

## Status

| Area | State |
|---|---|
| 7.4.0 kernel (v1.0.0) | Released. Intel flavor running on the reference server since 2026-11-19 (2, then 3 Arc Pro B50s). NVIDIA flavor built, never booted. |
| 7.4.1 kernel | Builds in CI (intel, nvidia, amd variants) from `ich777/unraid_kernel` 6.18.64. No ZFS, no md check, not compared with Lime's official inputs, not booted. |
| CI | GitHub-hosted builds work, about 40-45 min per variant. Artifacts only, no release workflow. |
| Upstream watch | Daily, but too noisy (mainline display fixes, every NVIDIA tag). |
| On-server auto build (`autokernel/`) | Working. A dry run on 7.4.0 built `6.18.60-Unraid-llm` with Lime's inputs, the 7.5 Xeon P2PDMA and DRM patches, ZFS 2.4.4 and NVIDIA open 580.196.07 (1,318 modules) in about 15 min. Running on the reference server, armed for the 7.4.1 update (2026-11-30). |
| Plugin | Read-only compatibility checker only (`plugin/p2p-compat-check`). `autokernel/` is its working core. |
| Repo hygiene | ~100 MB of binaries committed under `release-staging/`. Old name references. Root-level docs specific to 7.4.0. |
| Hardware | 3 x Arc Pro B50 + Arc A310 now. An NVIDIA L2 is coming. |

## Plan: pull requests in order

Each step has a self-contained brief in [handoffs/](handoffs/). Do them in order. Steps 01 and 04 can run in parallel with 02 and 03.

| # | PR | Brief | Depends on | Size |
|---|---|---|---|---|
| 00 | Rename to unraid-llm-kernel, docs overhaul, roadmap, handoffs (this PR) | n/a | | done in this PR |
| 01 | Repo hygiene + quieter upstream watch: move binaries to Releases, tidy layout, tune filters, close noise issues | [01](handoffs/01-repo-hygiene-and-watch.md) | 00 | S |
| 02 | 7.4.1 kernel: verified Lime inputs, one kernel `6.18.64-Unraid-llm`, ZFS 2.4.4, md check, P2P backports, release workflow tagged `7.4.1` | [02](handoffs/02-kernel-7.4.1.md) | 00 | L |
| 03 | NVIDIA open-module packs for 7.4.1 (overlay on the stock package's userspace), validated on the L2 | [03](handoffs/03-nvidia-module-packs.md) | 02 | M |
| 04 | Validation runbook + boot test of 7.4.1 on the reference server (3 x B50 and the L2), plus a disposable Unraid VM for install and rollback | [04](handoffs/04-validation-runbook.md) | 02 (03 for the L2 part) | M |
| 05 | inferzero follow-ups that depend on this kernel (DEVSYNC on B50s, P2P rule data, PR #111/#112 runs) | [05](handoffs/05-inferzero-followups.md) | the kernel booted | M, mostly runs |
| 06 | **The plugin** (`unraid-llm-kernel.plg`): install, update, NVIDIA overlay, update-OS guard, rollback, UI, CA listing | [06](handoffs/06-unraid-plugin.md) | 02, 03, 04 | XL. The last PR before new work. |

## Upstream

- 2026-12-01: posted the Unraid feature request "Kernel: enable CONFIG_PCI_P2PDMA and CONFIG_DMABUF_MOVE_NOTIFY" (https://product.unraid.net/p/kernel-enable-config_pci_p2pdma-and-config_dmabuf_move_notify-multi-gpu-peer-access-for-ai-llm-workloads). Against Lime's 7.4.1 config those options (plus the optional `HSA_AMD_P2P`) change exactly three lines, apart from compiler-detected values. If Lime ships it, the custom kernel is only needed for the Linux 7.5 Xeon patch (VM guests) and early access.

## After that

- Unraid 7.4.2+ and 7.5: repeat step 02 per release, automated by the watch (an Unraid stable alert opens a build PR).
- A "next" kernel line on a 7.5+ base with the ACS/ATS routing series, if a user needs ACS on together with P2P.
- More P2P measurements (B60/B70, PCIe 4.0 boards, AMD), collected from users through an issue template.

## Decisions taken

| Date | Decision | Why |
|---|---|---|
| 2026-11-19 | Separate kernel release name | `CONFIG_PCI_P2PDMA` changes `struct pci_dev`. Stock-built modules have to be refused. |
| 2026-11-19 | Install through `/boot/vers/<name>` + `unraidvers=` | It's Unraid's own mechanism, and stock files stay untouched |
| 2026-11-30 | One kernel per Unraid release, with NVIDIA as add-on packs | The variants differed only by name |
| 2026-11-30 | Tags follow the Unraid version, uname is `-Unraid-llm` | The owner asked for tags that match Unraid. uname has to start with the Linux version. |
| 2026-11-30 | NVIDIA userspace from the stock package, only open modules from here | No proprietary redistribution, and the same userspace as the stock plugin |
| 2026-11-30 | Linux 7.5 Intel Xeon P2PDMA patches: include. ACS/ATS rework: exclude. | Small and safe vs. large and risky |
| 2026-11-30 | Build on the server after Update OS (`autokernel/`), not only in CI | Unraid 7 has no public zip URL (Lime's account server hands out the download link to licensed keys), so the release's own files on the flash are the only clean source of Lime's inputs. CI builds stay useful for checking that a release builds and for published releases. |
