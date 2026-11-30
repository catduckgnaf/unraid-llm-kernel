# 05: inferzero follow-ups that involve P2P

## Goal

Produce the measurements upstream inferzero (`rizagp/inferzero`) asked for, and those that show whether P2P is worth having on PCIe 3.0 B50s. Post them on the right upstream threads. None of this changes this repo's code. The results go in [../p2pdma.md](../p2pdma.md).

## Context

- inferzero splits one model over N Intel GPUs (`serverz --gpus N`). At every layer the GPUs exchange partial sums, either through host memory or directly (`ARC_TP_P2P`). The direct path needs a P2PDMA kernel.
- The reference server runs the 35B-A3B MoE (Q4_K_M) on 3 x B50: `--gpus 3 -c 262144 --slots 4 --no-webui`, container image `ghcr.io/catduckgnaf/inferzero`, models in `/mnt/user/appdata/local_ai/models`.
- Upstream threads:
  - [#59](https://github.com/rizagp/inferzero/issues/59): B50 measurements. The P2PDMA findings were folded into upstream `docs/multi-gpu.md` (PR #64 closed after that).
  - [#107](https://github.com/rizagp/inferzero/pull/107): the original combined PR. Rizagp asked for it to be split. It became:
    - [#111](https://github.com/rizagp/inferzero/pull/111): tool-call constraint memo
    - [#112](https://github.com/rizagp/inferzero/pull/112): opt-in `ARC_TP_ATT_KVSPLIT`
    - [#113](https://github.com/rizagp/inferzero/issues/113): automatic GPU order design
  - Rizagp's rule: the docs stay about inferzero itself. Don't link this kernel project from inferzero PRs or docs.
- Measured on 3 x B50 with stock 2026.11.27.04, `ARC_TP_P2P=0` vs `=1`: direct is faster on prompts (+2-4 %), slower on generation (-1 to -13 %). With `=1` the logged sum wait is *lower* but the steps are longer, so the cost lands outside what `runz` counts. Rizagp wants the P2P choice to come from a generation-sized measured step, not bulk bandwidth.

## Tasks

1. **PR #111 (memo), the runs rizagp asked for:**
   - main's build on the B50s;
   - Gemma 4 12B, Gemma 4 26B-A4B (`GemmaCall`) and Flash Next (Qwen format), each with the memo on and off (`ARC_TOOL_PREFIX=0`): same arguments, speed;
   - the MSVC build and `tests/run_tests.ps1` wiring.

   These need models downloaded and the GPUs free. Ask the owner before stopping the production container.
2. **PR #112 (KVSPLIT):** a KL check against the f32 reference (`runz --dump-logits`, compared the way the inferzero docs describe). Also implement rizagp's request that GPUs without a kv-head don't load its weights or make its caches.
3. **Issue #113 (automatic GPU order):** design only, as rizagp laid out: measure links per GPU before placing shards, cache the result keyed by the device set and driver, use the fastest host link as rank 0, keep driver order on ties, and allow a manual override.
4. **`ARC_TP_DEVSYNC=1` on B50s (new, needs P2P):** `--gpus 2` and `--gpus 3`, `ARC_TP_P2P=1` with and without DEVSYNC, pp4096 / tg128 / 64K. If it fixes the generation loss of direct sums, that's the strongest argument for this kernel. Post it on #59 and add it to [../p2pdma.md](../p2pdma.md).
5. **Re-tune the reference server's multi-GPU setup.** The maintainer (2026-11-30): "today's [multi-GPU] setup is adjusted for one's specific config, so for your machine it needs to be tuned again." There's no multi-GPU tuner yet: `bench/gpu_sweep.sh` tunes one GPU, and an in-engine `--tune` is planned (`docs/plan-2026-11-30.md` section 6). Measure by hand on the P2P kernel, for the production model at 4K, 64K and 200K contexts and with `--slots 4` batched:
   - `--gpus 2` (the two x8 cards only) vs `--gpus 3` (adds the x4 card);
   - `--split layer` vs the default tensor split. The maintainer's x4 pair read prompts at 2,075 tok/s with the layer split against 1,149 tensor.
   - `ARC_TP_P2P=0` / `=1`;
   - GPU order: x4 card last (`ARC_GPU_ORDER` from PR #107's branch, or the automatic order when #113 lands);
   - `ARC_TP_ATT_KVSPLIT=1` (3 GPUs);
   - `ARC_TP_DEVSYNC=1` (task 4).

   Also run `bench/gpu_sweep.sh --quick` once per card kind for the single-GPU switches. Pick the best and safe combination (logits checked) for the production template, and record the table in [../p2pdma.md](../p2pdma.md).
6. **A generation-sized link test for the P2P rule:** time a generation-sized sum both ways (about 20 KB, 80 per token) and give rizagp numbers for the 0.8x-rule fix (#107 comment of 2026-11-30).

## Checks

Every run lists the inferzero release or commit, model and quantization, `--gpus`, context, switches, and two or three repetitions. Logits md5 or KL where numbers can move. Post to GitHub only with the owner's OK.

## Done when

#111 has its requested runs, #112 has its KL, DEVSYNC on B50s is measured and recorded here, and the ROADMAP is updated.

## Don'ts

Don't use `ARC_TP_EVSUM=1`. Don't stop the production inferzero container without the owner's OK; another session may be using the GPUs (check `docker ps` for test containers such as `iz111`). Don't post upstream without approval.
