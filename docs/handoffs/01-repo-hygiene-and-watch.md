# 01: Repo hygiene and quieter upstream watch

## Goal

A clean repo after the rename to `unraid-llm-kernel`: no binaries in git, docs organized by release, and an upstream watcher that only opens issues someone has to act on.

## Context

- The repo was renamed from `unraid-p2p-kernel` on 2026-11-30. GitHub redirects the old URL, but text references should change.
- `release-staging/` holds about 100 MB of committed binaries (`bzImage-intel`, `bzImage-nvidia`, `modules-*.tar.gz`). The same files are attached to release `v1.0.0`. Released `bzImage-intel` SHA-256 `328da9d9533f6cb7c9fe59b21300dbb96f572719217b2e4ff8c0200c885b2e9b` is byte-identical to the kernel the reference server has booted since 2026-11-19.
- The upstream watcher (`scripts/upstream_watch.py`, `watch-config.json`, `.github/workflows/upstream-watch.yml`) opened issues #7-#12. Most are noise. Decisions are in [../upstream-triage.md](../upstream-triage.md).

## Steps

1. **Binaries.** Check that the v1.0.0 release assets match `release-staging/SHA256SUMS` (`gh release download v1.0.0` + `sha256sum -c`). Then `git rm -r release-staging/` and add `release-staging/` to `.gitignore`. Don't rewrite history unless the owner asks (that's a force-push).
2. **Layout.** Move the 7.4.0-specific docs to `docs/releases/7.4.0/` (`BUILD.md`, `INSTALL.md`, `CHECKSUMS.md`) and `UNRAID-7.4.1-P2P-BACKPORT.md` to `docs/releases/7.4.1/BACKPORT.md`. Keep `LICENSES.md` at the root. Fix every link (README, AGENTS, docs). Move `build/intel`, `build/nvidia` and `build/7.4.1` under `build/7.4.0/{intel,nvidia}` and `build/7.4.1/`, or leave them and document why. Keep `build/build-kernel.sh` working for v1.0.0 reproduction.
3. **Name.** Replace `unraid-p2p-kernel` everywhere (the `scripts/upstream_watch.py` User-Agent, docs). `grep -rn unraid-p2p-kernel .` should return nothing outside `docs/releases/7.4.0/` history notes.
4. **Validation workflow.** `.github/workflows/validate.yml` checks phrases in `README.md` and links in four files. Change it to check that every relative Markdown link in all tracked `*.md` files resolves, to run `bash -n` on scripts, and to run both unit test suites.
5. **Watcher.**
   - Baseline: Unraid stable `7.4.1` / kernel `6.18.64`, after handoff 02 ships (until then keep 7.4.0).
   - `linux-kernel-releases`: alert only when the *Unraid* kernel changes. Either drop the source, or add a filter on the 6.18.y version Unraid currently ships.
   - `nvidia-open-modules`: instead of every NVIDIA tag, read the release tagged with the current Unraid kernel in `unraid/unraid-nvidia-driver` (`GET /repos/unraid/unraid-nvidia-driver/releases/tags/<uname>`, asset names `nvidia-<ver>-<uname>-1.txz` / `nvos-...`) and alert on new driver versions there.
   - DRM sources: keep `linux-mainline-p2pdma`, `linux-stable-p2pdma`, `linux-dmabuf`. For xe, i915 and amdgpu, keep only commits whose subject matches `p2p|dma-buf|dmabuf|migrate|reset|kfd|peer`.
   - Add a source for the PCI tree's `p2pdma` branch (`https://git.kernel.org/pub/scm/linux/kernel/git/pci/pci.git/log/?h=p2pdma`, HTML) labeled "queued for next merge window".
   - Update `tests/test_upstream_watch.py` fixtures for every filter change.
6. **Issues.** Comment on and close #7, #10, #11 and #12, each with the decision from `upstream-triage.md`. Leave #8 and #9 open until handoffs 02 and 03 ship.

## Checks

- `python3 -m unittest discover -s tests -v` and the plugin tests pass.
- `python3 scripts/upstream_watch.py --dry-run` lists no DRM display items, and NVIDIA items only for versions present in the unraid-nvidia-driver release for the baseline kernel.
- The validate workflow is green, and fails when you break a link on purpose (try it locally).

## Done when

No binaries in the tree, no old-name references, links checked in CI, and a dry run of the watcher produces only actionable items. The ROADMAP status row "Repo hygiene" is updated.

## Don'ts

Don't delete the v1.0.0 release or its assets. Don't force-push `main`. Don't give the watcher write access outside its `publish` job.
