# 02: The 7.4.1 kernel

## Goal

Publish GitHub Release **`7.4.1`** containing one kernel, **`6.18.64-Unraid-llm`**, built in GitHub Actions from verified Lime 7.4.1 inputs. Ship it with its module tree (md-mod with the Unraid driver, ZFS/SPL 2.4.4), checksums and a machine-readable manifest. No NVIDIA packs yet; that's handoff 03.

## Context

- **Update 2026-11-30:** the reference server builds 7.4.1 itself with [`autokernel/`](../../autokernel/README.md) after Update OS. That covers Lime-exact inputs, the 7.5 patches, ZFS and NVIDIA. This handoff is still the path to *published* CI releases. Note that the official zip has no public URL: `stable.dl.unraid.net/unRAIDServer-<ver>-x86_64.zip` returns 404 for 7.4.1, and Update OS gets its link from Lime's account server. CI has to take Lime's inputs from a checked source, such as a `bzmodules` uploaded by the owner, or ich777's tree diffed against one.

- Unraid 7.4.1 ships Linux `6.18.64-Unraid` and ZFS `2.4.4_6.18.64_Unraid-1_LT`. Per its release notes it builds more storage controller drivers into the kernel and drops `sata_inic162x` (data corruption, stable commit `86d16cc6de7f`).
- `.github/workflows/kernel-build-741.yml` already builds three variants (`intel-741`, `nvidia-741`, `amd-741`) from `ich777/unraid_kernel` release `6.18.64-Unraid` (SHA-256 `177852d0a1abafdf56074262ada1cec1daba55144ef2182b5455df6db15fa7d7`), with `build/7.4.1/config` and three patches. It doesn't build ZFS, doesn't check md-mod, and doesn't publish a release.
- **Provenance gap:** `build/7.4.1/config` (from the ich777 tarball) says `CONFIG_CC_VERSION_TEXT="gcc (GCC) 14.2.0"`, while Lime's own 7.4.0 config said GCC 16.2.0. Check whether the ich777 tree equals Lime's before trusting it.
- The variants differed only in `LOCALVERSION`. Build one kernel. See [../upstream-triage.md](../upstream-triage.md) for exactly what goes in.
- Naming: see [../ROADMAP.md](../ROADMAP.md#naming).

## Inputs

| Input | Where | How to verify |
|---|---|---|
| Lime's 7.4.1 kernel config, patches, md sources | `usr/src/linux-6.18.64-Unraid/` inside 7.4.1's `bzmodules` (squashfs) inside the official `unRAIDServer-7.4.1-x86_64.zip` | Find the official download URL, then download in CI, `unzip bzmodules`, `unsquashfs -d x bzmodules usr/src`. Record the zip SHA-256 and say where you got it. If Lime doesn't publish a checksum, record ours and note that. |
| Kernel tree | Either kernel.org `linux-6.18.64.tar.xz` + Lime's patches (preferred, the same method as v1.0.0) or the ich777 tarball | kernel.org: check the SHA-256 against `sha256sums.asc`. ich777: diff its `.config`, patches and `drivers/md` against Lime's. |
| P2P patches | `build/7.4.1/src/0001-pci-p2pdma-x86-ifdef.patch`, `0002-pci-p2pdma-intel-xeon-adapted.patch`, `0003-drm-vma-8tb.patch` | Compare 0001 and 0002 against upstream `24bc5d64ddc2` / `803285675d46` (pci.git `p2pdma` branch). The adapted 0002 must keep the same CPU list and logic. |
| Possible backports | `e7b44579a6b4`, `0b9df403ddfa` (allowlist entries), `1b82c6657e95`, `7c4d6505a1f8`, `ae57c51f0f4a`, `fa291d6429eb` (P2PDMA fixes), `3bc497a40178` (xe diagnostics) | First check whether 6.18.64 already has them: `git log v6.18..v6.18.64 -- drivers/pci/p2pdma.c` in a stable clone, or search the stable tree. Backport only what's missing and applies cleanly. List each one in the manifest. |
| OpenZFS | `https://github.com/openzfs/zfs/releases/download/zfs-2.4.4/zfs-2.4.4.tar.gz` | Check the SHA-256 against the release. The version must match `zfs version` on stock 7.4.1. |

## Steps

1. **Fetch and record the inputs** in a new workflow `.github/workflows/release-kernel.yml` (with `workflow_dispatch` taking an `unraid_version` input, and on tags matching `[0-9]+.[0-9]+.[0-9]+*`). Write `manifest.json` with each input's URL, SHA-256 and version.
2. **Compare the trees.** Fail the job if the config, patches or md sources taken from the official zip differ from the ones used for the build. Commit the extracted Lime config and patches under `build/7.4.1/lime/` (the kernel config and GPL patches can be redistributed; never commit the zip itself).
3. **Configure.** Start from Lime's config. Set `LOCALVERSION="-Unraid-llm"` and turn on `PCI_P2PDMA`, `DMABUF_MOVE_NOTIFY` and `HSA_AMD_P2P`, then `make olddefconfig`. Diff the final `.config` against Lime's and **fail if anything other than those options and compiler-detected lines changed** (store the expected diff as `build/7.4.1/expected-config.diff`). Check that every `=y` in Lime's config is still `=y`, especially the storage drivers 7.4.1 builds in.
4. **Build** `bzImage` and modules with `INSTALL_MOD_STRIP=1`. Keep xz module compression, as Lime does. Build OpenZFS 2.4.4 against the tree (`./configure --with-linux=$KSRC --with-linux-obj=$KSRC && make -C module`), strip it, xz-compress `spl.ko` and `zfs.ko` into `lib/modules/<uname>/extra/`, and run `depmod -b`.
5. **Check:**
   - `kernelrelease` is `6.18.64-Unraid-llm`.
   - `System.map` has `pci_p2pdma_add_resource`.
   - `md-mod.ko.xz` exists and has the `unraidd` and `unraid_sync` strings.
   - The module count is within ±2 of stock 7.4.1. Get the stock count from `bzroot`; unpack it in CI from the official zip, read only, never publish it.
   - The `vermagic` of zfs, spl and md-mod starts with the uname.
   - Every module that is `=m` in Lime's config exists.
6. **Package** `bzimage-7.4.1-6.18.64-Unraid-llm`, `modules-7.4.1-6.18.64-Unraid-llm.tar.xz` (paths rooted at `lib/modules/6.18.64-Unraid-llm/`), `SHA256SUMS` and `manifest.json`. Add GitHub build provenance (`actions/attest-build-provenance`).
7. **Release** as a **draft** GitHub Release tagged `7.4.1`. Mark it pre-release until handoff 04 records a boot test. The release notes must list the inputs, the changes from Lime, the checks that passed, and "not yet booted".
8. **Replace** `kernel-build-741.yml` with the new workflow, and keep `kernel-build.yml` (7.4.0) for reproducing v1.0.0. Update `plugin/compatibility.tsv` with `7.4.1	6.18.64-Unraid	7.4.1 (pre-release)`.
9. **Docs:** add `docs/releases/7.4.1/README.md` (inputs, diff, checks, known gaps), and update the README release table and the ROADMAP status.

## Checks

- The workflow passes from a clean run, in less than `timeout-minutes: 180`.
- Running it twice gives the same config and module list. Bit-identical binaries aren't required, but record whether they are.
- `assemble-local-bzroot.sh` run against the stock 7.4.1 `bzroot` (extracted in CI, discarded afterward) succeeds, and the result contains `lib/modules/6.18.64-Unraid-llm`. This proves the asset works with the script.

## Done when

The draft pre-release `7.4.1` exists with the assets above, a manifest that traces every input, and passing checks. Issue #9 links to it.

## Don'ts

Don't publish `bzroot`, `bzmodules`, `bzfirmware` or the zip. Don't drift from 6.18.64. Don't backport the Linux 7.5 ACS/ATS series. Don't mark it a full (non-pre) release before handoff 04.
