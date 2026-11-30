# PCI P2PDMA for multi-GPU inference

This is the main reason the project exists. This page covers what P2PDMA is, how to check whether you have it, what decides whether two GPUs actually get a direct path, what was measured, and what's coming in Linux 7.5.

## What it is

PCI peer-to-peer DMA lets one PCIe device read or write another device's memory (a GPU's VRAM BAR) without bouncing through system RAM. In Linux it's the `CONFIG_PCI_P2PDMA` framework (`drivers/pci/p2pdma.c`). Drivers that hand GPU memory to other devices through dma-buf also need `CONFIG_DMABUF_MOVE_NOTIFY`.

For Intel Arc on Linux the chain is:

```
inferzero / llama.cpp SYCL / vLLM XPU / oneCCL
  -> Level Zero (zeDeviceCanAccessPeer, zeCommandListAppendMemoryCopy across devices)
    -> compute-runtime (NEO)
      -> xe kernel driver: dma-buf export/import of VRAM
        -> PCI P2PDMA: pci_p2pdma_distance() decides whether the two devices may talk directly
```

If the kernel has no P2PDMA, xe can't map one card's VRAM for the other. Level Zero reports **no peer access**, and every copy between GPUs goes GPU → RAM → GPU. Unraid's stock kernels (7.4.0 / 6.18.60 and 7.4.1 / 6.18.64) ship with:

```
# CONFIG_PCI_P2PDMA is not set
# CONFIG_DMABUF_MOVE_NOTIFY is not set
```

## Checking a kernel

```sh
grep P2PDMA /boot/config-$(uname -r)                  # most distributions
zcat /proc/config.gz | grep P2PDMA                    # if the kernel exposes its config
grep -c ' pci_p2pdma_add_resource$' /proc/kallsyms    # works everywhere: 1 = built in, 0 = not
```

Then ask the GPU stack. With inferzero's probe in a container that has both render nodes:

```sh
docker run --rm --device /dev/dri/renderD128 --device /dev/dri/renderD130 \
  -v /path/to/inferzero:/iz -w /iz <inferzero image> ./bin/mgpu_probe
```

Look at the `pair / peer / path` table. `peer yes` with working "direct" rows means P2P works end to end. Intel's own test is `ze_peer` from level-zero-tests. That's what the Linux 7.5 Xeon patch was tested with.

The log line from inferzero at load tells you what it picked:

```
inferzero: the GPUs' sums go straight from GPU to GPU (4.8 GB/s directly against 5.6 through host memory)
inferzero: the GPUs' sums go through host memory (the driver reports no peer access between them)
```

## What decides whether two GPUs get a direct path

Even with P2PDMA built in, `pci_p2pdma_distance()` can refuse a pair:

1. **A shared upstream PCIe switch.** Two devices under one switch can always talk. Many cards (the Arc Pro B50 included) have an internal bridge, which is why `lspci` shows a 2.5GT/s x1 link on the card itself. That's the card's internal bridge, not the slot link. Check the root port's link (`lspci -vv -s <root port>`) for the real speed.
2. **Otherwise the traffic goes through the CPU's root complex**, which is allowed only if:
   - the host bridge is on `pci_p2pdma_whitelist[]` (Intel Skylake-E `8086:2020`, `8086:2030`-`2033`, and so on; recent kernels keep adding entries), **or**
   - `cpu_supports_p2pdma()` returns true: AMD Zen and newer, and in Linux 7.5 the listed Intel Xeon server generations (see below).
3. **ACS and IOMMU.** If ACS redirection is on for a port in the path, transfers are sent up to the root complex. If an IOMMU is translating, the peer address has to be mapped. Passthrough is the simple case. **Unraid's kernel defaults to passthrough** (`CONFIG_IOMMU_DEFAULT_PASSTHROUGH=y`), so `iommu=pt` on the boot line changes nothing there. Having IOMMU groups doesn't mean translation is on. Check with `cat /sys/kernel/iommu_groups/*/type | sort | uniq -c`: `identity` means passthrough, while `DMA` or `DMA-FQ` means translated. The reference server shows 168 groups, all `identity`. Its direct copies are still slower than host copies for bulk transfers (4.8 against 5.6-6.0 GB/s), and the IOMMU isn't the cause. The likely limit is the peer path between root ports through the Skylake-SP CPU. Unraid's `pcie_acs_override=` patch changes how devices are grouped for VFIO. It doesn't create P2P paths.
4. **Both GPUs on the same CPU socket.** Root-complex P2P across sockets (over UPI) is often missing or slow. Put cards that will be split together on one socket's root ports, and pin the container to that NUMA node.
5. **Resizable BAR.** The peer has to be able to map the whole VRAM BAR. The B50s show `BAR 2: current size: 16GB`. If you see 256 MB, turn on Above 4G decoding and Resizable BAR in the BIOS.

6. **Kernel config dependencies.** `PCI_P2PDMA` depends on `ZONE_DEVICE`, which needs `MEMORY_HOTPLUG` and `MEMORY_HOTREMOVE`. If any of those is off, `make olddefconfig` silently turns P2PDMA off again. Lime's config has them, and the build scripts here fail if `CONFIG_PCI_P2PDMA=y` doesn't survive `olddefconfig`.

The maintainer's own guide covers the same ground for any distribution: [inferzero "Several GPUs"](https://rizagp.github.io/inferzero/multi-gpu.html#p2pdma), also `site/multi-gpu.html` in the repo. Two measurements from it matter here:
- **Same socket:** moving one B50 under the same CPU as the other took the split prompt from about 710 to about 975 tok/s.
- **A card in a chipset or x4 slot sets the pace for the whole split.** There, the layer split (`--split layer`) needs far less traffic: 2,075 against 1,149 tok/s on that pair. That's relevant to the reference server's third B50 on x4.

The maintainer also notes that multi-GPU settings are tuned per machine. A setup measured on one board (slots, sockets, card count) has to be measured again on another. See [handoff 05](handoffs/05-inferzero-followups.md).

Reference server topology (dual Xeon Gold 6140, Skylake-SP, model 85):

```
00:00.0 Host bridge  8086:2020 Sky Lake-E DMI3     (allowlisted)
3a:00.0 Root Port A  8086:2030 -> 3d:00.0 Arc Pro B50  (PCIe 3.0 x8)
3a:02.0 Root Port C  8086:2032 -> 41:00.0 Arc Pro B50  (PCIe 3.0 x8)
17:xx   Root Port    ...       -> 1a:00.0 Arc Pro B50  (x4)
b1:00.0 Arc A310 (other socket, transcoding, not split)
```

## Measured results (inferzero, 35B-A3B MoE, Q4_K_M)

| | Host RAM (stock or `ARC_TP_P2P=0`) | Direct (P2PDMA) |
|---|---|---|
| `mgpu_probe`, 20 KB copy | 16-28 µs | 11-14 µs |
| `mgpu_probe`, 40 MB copy | 2.8-2.9 GB/s | 4.8 GB/s |
| 2 x B50, pp4096 | 1,460 tok/s | 1,490-1,494 tok/s |
| 2 x B50, generation | 66.8 tok/s | 63.2-64.2 tok/s |
| 2 x B50, 27B dense, 4 batched chats | 59.1 tok/s | 62.2 tok/s |
| 3 x B50, pp4096 | 1,460-1,478 tok/s | 1,521-1,531 tok/s |
| 3 x B50, pp65536 | 1,217-1,222 tok/s | 1,243-1,251 tok/s |
| 3 x B50, tg after 64K | 54.7 tok/s | 50.5 tok/s |
| Logits | identical (md5) | identical (md5) |

What that means:
- **On PCIe 3.0 x8, direct transfers help prompt processing (2-4 %) and hurt generation (1-13 %).** Generation's sums are small (about 20 KB, 80 per token) and wait on latency and synchronization, not bandwidth. inferzero's rule for picking direct sums currently compares bulk bandwidth (direct at least 0.8x of host). Rizagp agreed it should compare a generation-sized step instead, and that fix is being worked on upstream.
- **The things that need peer access are where it pays off.** inferzero's `ARC_TP_DEVSYNC=1` (sums meet on the GPUs through memory semaphores, Linux drivers 25.18 / 26.40) measured +7.2 % (35B-A3B) and +10.4 % (27B) on two Pro B70s with `ARC_TP_P2P=1`. It needs peer access, so it can't run on stock Unraid. Two B60s on PCIe 4.0 x8 gained 13-17 % on prompts from direct sums.
- **`ARC_TP_EVSUM=1` crashed or hung on the B50s** (segfault, xe engine reset with a devcoredump). Leave it off.

Sources: [rizagp/inferzero#59](https://github.com/rizagp/inferzero/issues/59), [#107](https://github.com/rizagp/inferzero/pull/107), and inferzero `docs/multi-gpu.md` ("No peer access on Linux: a kernel without P2PDMA", "Sums straight between GPUs", `ARC_TP_DEVSYNC`).

## inferzero switches that involve P2P

| Switch | Default | Meaning |
|---|---|---|
| `ARC_TP_P2P=0` / `1` | Automatic, by bulk link timing at load | Force sums through host RAM, or force direct whenever peer access exists |
| `ARC_TP_DEVSYNC=1` | off | Direct sums synchronized on the GPUs. Needs peer access. Worth testing on B50s with this kernel. |
| `ARC_TP_EVSUM=1` | off | Event-based GPU-side sums. **Hangs on B50s**, don't use. |
| `ARC_XSPLIT_TP=1` | off | Cached experts first on a split MoE. Same logits, same speed on B50s. |
| `ARC_GPU_ORDER=a,b,c` | driver order | Opt-in GPU order (PR #107). Rizagp wants it automatic, from links measured before placement ([rizagp/inferzero#113](https://github.com/rizagp/inferzero/issues/113)). |
| `ARC_TP_ATT_KVSPLIT=1` | off | One kv-head per GPU on 3+ GPUs ([rizagp/inferzero#112](https://github.com/rizagp/inferzero/pull/112)) |

## VMs

P2P **inside a VM** is decided by the **guest** kernel, which sees QEMU's virtual host bridge (`8086:29c0` on q35) rather than the real one. That bridge isn't on the allowlist, so a guest kernel refuses P2P between two passed-through GPUs even when the host hardware could do it. That's exactly what the Linux 7.5 Intel patch below fixes, for guests whose virtual CPU reports a listed Xeon model (use `host-passthrough` CPU mode). On the Unraid side, the GPUs have to be in separate or allowed IOMMU groups for VFIO, and the guest needs its own P2PDMA-enabled kernel with the patch. The Unraid kernel from this project isn't involved.

## Linux 7.5: queued P2PDMA changes

Queued in the PCI tree (`git.kernel.org/pub/scm/linux/kernel/git/pci/pci.git`, branch `p2pdma`, also in `next`) for the 7.5 merge window. Linux 7.4 is at rc5 as of 2026-11-29.

| Commit | Author | What it does | For this project |
|---|---|---|---|
| `24bc5d64ddc2` | Pavel Popov (Intel) | Moves the `CONFIG_X86` `#ifdef` out of `cpu_supports_p2pdma()`. Needed by the next one. | Backported in the experimental 7.4.1 set (`build/7.4.1/src/0001-...`) |
| `803285675d46` | Pavel Popov (Intel) | `cpu_supports_p2pdma()` returns true for Intel Xeon Skylake-SP (`INTEL_SKYLAKE_X`), Ice Lake-SP/D, Sapphire, Emerald, Granite (X/D), Sierra Forest, Clearwater Forest and Diamond Rapids. Tested with `ze_peer` on Arc Pro B60s in a VMware guest. | Backported (`0002-...-adapted.patch`). **A no-op on the reference server's bare metal**, because its host bridge `8086:2020` is already allowlisted. It helps when the host bridge isn't on the list: VMs (VMware, Hyper-V, KVM q35), and boards whose host bridge ID is missing from the allowlist. It's cheap and safe to keep. It matters more for the guest kernel in a VM. |
| `0904faf999e2` ... `ddf4e7a4d89b` (19 commits) | Leon Romanovsky | Rework of ACS/ATS routing: decides peer routing from the directional ACS controls along the path, by TLP class, handles ATS-translated requests and device-specific ACS redirection, and adds KUnit tests. About 2,500 lines across 10 files. | **Don't backport into 6.18.** It's too large and touches IOMMU and ACS behavior Unraid relies on. It matters for systems with ACS or IOMMU translation on. Pick it up when Unraid moves to a 7.5+ kernel, or in a separate "next" build if needed. |

Already in mainline 7.3/7.4, not in 6.18 (check whether 6.18.y stable picked them up before backporting): `e7b44579a6b4` (Xeon E3/E5/E7 v4 host bridge allowlist), `0b9df403ddfa` (Haswell client host bridge), `1b82c6657e95` / `7c4d6505a1f8` / `ae57c51f0f4a` / `fa291d6429eb` (lifetime and correctness fixes), and `3bc497a40178` (xe: p2pdma distance check verbose via dynamic debug, useful for diagnosing refusals). See [handoff 02](handoffs/02-kernel-7.4.1.md).
