# Agent guide

Read this first if you're an LLM agent (or a person) picking up work here. Everything you need is in the repo. There's no outside history to reconstruct.

## Read in this order

1. [README.md](README.md): what the project is and its state
2. [docs/ROADMAP.md](docs/ROADMAP.md): scope, naming, PR order, decisions already taken
3. The handoff you were given in [docs/handoffs/](docs/handoffs/). Each one names its inputs, steps, checks and "done" criteria.
4. [docs/unraid-kernel-internals.md](docs/unraid-kernel-internals.md) before touching anything about boot files, `bzroot` or plugins
5. [docs/p2pdma.md](docs/p2pdma.md) before claiming anything about P2P

## Rules

- **Never touch a live Unraid server unless the person you're working for explicitly says to**: no writes to `/boot`, no reboots, no stopping containers or the array. Building, reading and dry runs are fine. Boot tests happen only through [handoff 04](docs/handoffs/04-validation-runbook.md), with the owner present.
- **Exact versions only.** A kernel is for one Unraid release and its Linux version. Never relabel an artifact for another release. When an input can't be verified (hash, source, config), stop and report it as missing. Don't guess.
- **Don't redistribute** Lime's `bzroot`, `bzmodules`, `bzfirmware` or release zips, or NVIDIA's proprietary userspace or firmware. Fetching them in CI to *read* inputs is fine, but publishing them isn't.
- **Don't claim untested things.** A green build isn't a boot test. A boot test isn't a P2P test. Docs and release notes must say which tests were run, on which hardware.
- **Keep the stock path untouched.** Installs go in `/boot/vers/<name>/`. Never overwrite `/boot/bzimage`, `/boot/bzroot` or the stock syslinux entry.
- Keep private details out of this public repo: no IPs, hostnames beyond "the reference server (Uranium)", credentials, or personal paths.
- One topic per pull request. Use the handoff number in the branch name (`02-kernel-741`) and say in the PR which checks were run.

## Repo facts that save time

- CI builds a full Unraid kernel on `ubuntu-latest` in about 40-45 minutes. Keep `timeout-minutes` around 120-180 if a job also builds ZFS and NVIDIA packs.
- `build/build-kernel.sh <variant>` needs `KERNEL_SRC` (clean tree) and `OUTPUT_DIR` (empty dir), and checks the kernel release and P2P options.
- `build/assemble-local-bzroot.sh <stock-bzroot> <modules.tar.gz> <kernel-release> <out>` rebuilds a `bzroot` locally. It never writes to `/boot`.
- `plugin/p2p-compat-check` is the read-only checker. `plugin/compatibility.tsv` lists the exact (Unraid, stock kernel) tuples.
- Tests: `python3 -m unittest discover -s tests -v` and `python3 -m unittest discover -s plugin -p 'test_*.py'`.
- The stock nvidia-driver plugin's package cache is keyed on the Linux version only (`6.18.64`), shared by stock and custom kernels. See handoff 03.
