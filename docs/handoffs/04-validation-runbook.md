# 04: Validation runbook and boot tests

## Goal

Write `docs/validation.md`, a repeatable test runbook. Then use it to boot-test release `7.4.1` on the reference server (and the L2 once it's there), and run install and rollback in a disposable Unraid VM. Record the results in the release notes.

## Context

- Reference server "Uranium": 2 x Xeon Gold 6140 (Skylake-SP), 251 GB RAM, legacy BIOS boot.
  - GPUs: 3 x Arc Pro B50 (`3d:00.0` and `41:00.0` on Sky Lake-E root ports at PCIe 3.0 x8; `1a:00.0` on x4) and an Arc A310 (`b1:00.0`, transcoding).
  - The NVIDIA L2 is coming.
- As of 2026-11-30 it runs **Unraid 7.4.0 on `6.18.60-Unraid-p2p`** (v1.0.0), installed in `/boot/vers/p2p` with `unraidvers=p2p` as the menu default. Stock "Unraid OS" is still there. Syslinux backups: `syslinux.cfg.bak-20261119-pre-p2p`, `...-pre-p2p-default`.
- It runs production containers: an inferzero server on all three B50s, Plex, Home Assistant, VMs and more. **Every reboot needs the owner's go-ahead.**
- How Unraid boots and how to install alongside stock: [../unraid-kernel-internals.md](../unraid-kernel-internals.md).

## Upgrade sequence for the reference server (7.4.0 to 7.4.1)

1. Before Tools → Update OS, set the syslinux default back to "Unraid OS" (keep a backup of `syslinux.cfg`). Otherwise the next boot loads the old 7.4.0 set from `/boot/vers/p2p`.
2. Update OS to 7.4.1 and reboot into **stock 7.4.1**. Check the array, ZFS, Docker, VMs and plugins. inferzero keeps working without P2P (it falls back to host-memory sums, which on these links costs only 2-4 % on prompts).
3. Download the `7.4.1` release assets, check `SHA256SUMS`, and run `assemble-local-bzroot.sh /boot/bzroot modules-7.4.1-*.tar.xz 6.18.64-Unraid-llm /tmp/bzroot-llm`.
4. Create `/boot/vers/llm-7.4.1/` with `bzimage` (custom), `bzroot` (assembled), and stock `bzmodules`, `bzfirmware` and `bzroot-gui` copied from `/boot`, plus five `.sha256` files (`sha256sum f | cut -c1-64 > f.sha256`). Add the entry:
   ```
   label Unraid OS LLM kernel (6.18.64-Unraid-llm)
     kernel /vers/llm-7.4.1/bzimage
     append initrd=/vers/llm-7.4.1/bzroot pci=realloc=off unraidvers=llm-7.4.1
   ```
   (Copy the stock entry's `append` options.) Don't make it the default yet.
5. Reboot and pick the LLM entry at the console (5-second menu) or over IPMI. Run the checklist below. If it passes, make it the default.
6. Clean up `/boot/vers/p2p` (7.4.0) only after 7.4.1 has run a week.

## Checklist (record every result in `docs/releases/7.4.1/validation.md`)

| # | Check | Pass |
|---|---|---|
| 1 | `uname -r`, `cat /proc/cmdline` | `6.18.64-Unraid-llm`, `unraidvers=llm-7.4.1` |
| 2 | `grep -c ' pci_p2pdma_add_resource$' /proc/kallsyms` | `1` |
| 3 | `lsmod` shows md_mod, zfs, xe (and i915 for the A310) | all loaded |
| 4 | Array starts, `mdcmd status` shows `mdState=STARTED`, no parity errors. `zpool status` if any pools. | ok |
| 5 | `dmesg` has no `Call Trace`, `BUG`, or xe `engine reset` | none |
| 6 | Docker and VMs start, `/dev/dri/by-path` lists every GPU | ok |
| 7 | BAR size on each B50 (`lspci -vv -s 3d:00.0 \| grep 'BAR 2'`) | 16GB |
| 8 | `mgpu_probe` with all B50 render nodes | `peer yes` for every pair, direct rows work |
| 9 | inferzero `runz --bench-pp 4096 --n 128 --gpus 2` and `--gpus 3`, `ARC_TP_P2P=0` vs `=1`, logits md5 the same | numbers recorded, logits identical |
| 10 | A 24-hour soak: the normal inferzero server under real load | no resets or hangs |
| 11 | NVIDIA (after handoff 03): the stock package for `<ver>` + our pack, `nvidia-smi`, a CUDA container | works |
| 12 | Rollback: boot stock "Unraid OS", everything works | ok |

## Disposable VM tests (before the plugin, handoff 06)

Set up an Unraid 7.4.1 trial in a VM (a nested VM on the reference server, or another host). Give it a USB image or virtual flash, two disks for a small array, and no GPUs. Test: assembling and installing the `/boot/vers` set, booting it, a deliberately broken `.sha256` (should stop with a checksum error), rollback, and Tools → Update OS with the custom entry present. Write down what Update OS does to `/boot/vers` and `syslinux.cfg`. The plugin's design depends on it.

## Done when

`docs/validation.md` exists. The 7.4.1 checklist is filled in and linked from the release notes. The release is changed from pre-release to release, with the hardware it was tested on listed.

## Don'ts

Don't reboot the reference server or stop its containers without the owner present and agreeing. Don't delete the stock entry or the stock files at the top of `/boot`. Don't run `ARC_TP_EVSUM=1` (it hangs B50s).
