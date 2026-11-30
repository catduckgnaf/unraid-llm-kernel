# Upstream triage (2026-11-30)

Decisions on the open `upstream-update` issues and on new upstream work, for the 7.4.1 kernel with and without NVIDIA. Every update to this page should say when each decision was made.

## Principle

**Follow Unraid's kernel, not kernel.org's.** Each release of this project uses exactly the Linux version Lime ships in that Unraid release, with only the changes listed here on top. Newer stable kernels, mainline driver fixes and new NVIDIA releases are taken only when they fix something we've seen, or are needed for P2P, or are what the stock Unraid plugins publish for that kernel.

## Issues

| Issue | Alert | Decision for 7.4.1 | Action |
|---|---|---|---|
| #9 | Unraid stable 7.4.1 (Linux 6.18.64-Unraid) | **The target.** Build 7.4.1 from verified Lime inputs. | [handoff 02](handoffs/02-kernel-7.4.1.md). Close when the `7.4.1` release is published. |
| #7 | Linux LTS 6.18.65 (6.18.66 is out now too) | **Don't adopt.** Unraid 7.4.1 is 6.18.64, and a kernel ahead of Lime's breaks ZFS userspace matching and plugin expectations. | Close as "tracked through Unraid releases". Change the watcher so kernel.org releases only alert when Unraid adopts them ([handoff 01](handoffs/01-repo-hygiene-and-watch.md)). |
| #8 | 14 NVIDIA open-module releases (580.196.11 ... 620.73.04) | **Build only the versions Unraid publishes for 6.18.64:** 580.196.07, 595.45.04, 595.112.13, 615.78.08, 620.70.06, 620.73.04 (`nvos` open only for 620.70.06). Start with **620.70.06**, the only one with a stock `nvos` package, then 580.196.07 for existing users. All of them support the NVIDIA L2 (Ada generation). | [handoff 03](handoffs/03-nvidia-module-packs.md). Change the watcher to compare against the versions in `unraid/unraid-nvidia-driver` releases, not every NVIDIA tag. |
| #12 | xe: hwmon unregister before unplug (`72296e02b46a`), serialize migrate ULLS enter vs pending exit (`8f3b845bc30b`) | **Don't backport now.** Mainline only. The hwmon fix is about hot-unplug, and the ULLS race hasn't been seen here. Revisit `8f3b845bc30b` if xe engine resets or migrate hangs show up under multi-GPU load: the 2026-11-19 `ARC_TP_EVSUM` hang produced `engine_class=ccs` resets, which is a different engine. | Close with a note. Watch xe for `p2p`, `dma-buf`, `migrate` and `reset` subjects only. |
| #11 | 6 i915 display fixes | **Not applicable.** Display, PSR and laptop quirks. The A310 is used only for transcoding. | Close. Drop i915 from the watcher, or keep only `i915/gt` and `dma-buf` subjects. |
| #10 | 23 AMDGPU commits | **Not applicable.** Display and APU fixes, no P2P or KFD peer changes. | Close. Keep the AMDGPU watch only for `kfd`, `p2p` and `dma-buf` subjects. |
| #2 | Plugin tracking issue | The last big piece. See [handoff 06](handoffs/06-unraid-plugin.md). | Keep open. |

## What goes into the 7.4.1 kernel

One kernel, `6.18.64-Unraid-llm`, for every GPU setup. The Intel, NVIDIA and AMD v1.0.0 variants differed only in `LOCALVERSION`. NVIDIA modules are built outside the kernel and ship as separate packs.

| Change | Status | Why |
|---|---|---|
| `CONFIG_PCI_P2PDMA=y` | required | The point of the project |
| `CONFIG_DMABUF_MOVE_NOTIFY=y` | required | dma-buf move notification for importers (xe, amdgpu P2P) |
| `CONFIG_HSA_AMD_P2P=y` | include | A plain bool, only active with amdgpu KFD. Lets one kernel serve AMD setups too. Untested on hardware. |
| `24bc5d64ddc2` + `803285675d46` (Intel Xeon P2PDMA) | include (already in `build/7.4.1/src/0001`, `0002`) | Queued for Linux 7.5. A no-op on allowlisted bare-metal host bridges. Helps boards whose host bridge isn't on the list. Compare the adapted `0002` against the final upstream diff before release. |
| `6a68105dac4f` (DRM: 64-bit `drm_vma_manager` mmap range to 8 TiB) | include (already `0003`) | Room for many large VRAM mappings across several GPUs. Low risk. |
| `e7b44579a6b4`, `0b9df403ddfa` (Xeon v4 and Haswell host bridge allowlist entries) | **check 6.18.64 first**, backport if missing | Older Xeon boards are common in homelabs. Tiny table additions. |
| `1b82c6657e95`, `7c4d6505a1f8`, `ae57c51f0f4a`, `fa291d6429eb` (P2PDMA lifetime and correctness fixes, 7.4) | **check 6.18.64 first**, backport if missing and they apply cleanly | Fixes in code we're now turning on |
| `3bc497a40178` (xe: p2pdma distance check verbose via dyndbg) | optional | Diagnostics: `echo 'file xe_* +p' > /sys/kernel/debug/dynamic_debug/control` shows why a pair was refused |
| Leon Romanovsky's 19-patch ACS/ATS routing series (7.5) | **exclude** | Too large and too risky for a 6.18 backport. Revisit with a 7.5+ base. |
| OpenZFS 2.4.4 built against the kernel | required | Unraid's ZFS userspace is 2.4.4 (`2.4.4_6.18.64_Unraid-1_LT`) |
| md-mod with `md_unraid` | required, verify after build | The array driver |

### With NVIDIA

The kernel is the same. Add one NVIDIA open-module pack per driver version (see the #8 row), built against `6.18.64-Unraid-llm` and its `Module.symvers`, with all five modules (`nvidia`, `nvidia-uvm`, `nvidia-modeset`, `nvidia-drm`, `nvidia-peermem`). Userspace and GSP firmware come from the stock `unraid/unraid-nvidia-driver` package for the same driver version. NVIDIA P2P (`nvidia-peermem`, GPUDirect) needs two NVIDIA GPUs whose driver allows P2P (datacenter and pro cards). A single L2 won't use P2P; the kernel matters for it only because the stock plugin has no packages for a custom kernel name.

### Without NVIDIA

The same kernel and ZFS. No packs. The stock nvidia-driver plugin should be uninstalled, or it will log failed downloads at boot.
