# 06: The Unraid plugin (`unraid-llm-kernel.plg`)

## Goal

An Unraid plugin that does for this kernel what the stock nvidia-driver plugin does for NVIDIA drivers:
- shows what's installed and what's available for *this* Unraid release;
- installs the matching kernel safely next to stock;
- integrates NVIDIA;
- guards Unraid OS updates;
- rolls back in one click.

This is the last big PR before new work (issue #2).

## Context

- Read [../unraid-kernel-internals.md](../unraid-kernel-internals.md) completely. The plugin automates its install method: `/boot/vers/<name>` + `unraidvers=`.
- Already there: `plugin/p2p-compat-check` (read-only, exit codes 0 match, 1 mismatch, 2 unknown, 3 unavailable) and `plugin/compatibility.tsv`.
- Model to copy: `/boot/config/plugins/nvidia-driver.plg` on any server with that plugin (source: `github.com/unraid/unraid-nvidia-driver`). Its pattern:
  - The `.plg` is XML with `ENTITY` definitions.
  - `<FILE>` blocks download a `.txz` of the plugin's own files (`/usr/local/emhttp/plugins/<name>/`) and run `upgradepkg`.
  - An inline install script runs at every boot: it reads `settings.cfg`, looks up GitHub release assets by kernel version through the API (with a rate-limit check), downloads to `/boot/config/plugins/<name>/packages/<ver>/` with `.md5` checks, and runs `installpkg`.
  - A Settings page (`.page` + PHP) with a driver dropdown, an update check and notifications.
- Release assets (handoffs 02 and 03): `bzimage-<unraid>-<uname>`, `modules-<unraid>-<uname>.tar.xz`, `nvidia-open-<drv>-<uname>.tar.xz`, `SHA256SUMS`, `manifest.json`.
- From the Community Applications requirements found earlier: a public repo, a root OSI `LICENSE`, a non-empty `<Profile>` in `ca_profile.xml`, a valid plugin wrapper, then CA's Validate and Scan, then review.

## Design

### Files

```
plugin/
  unraid-llm-kernel.plg                 # XML wrapper: entities, FILE blocks, install/remove scripts, CHANGES
  src/usr/local/emhttp/plugins/unraid-llm-kernel/
    UnraidLLMKernel.page                # Settings page
    include/*.php                       # status, actions (CSRF-protected)
    scripts/ulk                         # one CLI does all work; the UI calls it
  build-plugin.sh                       # builds unraid-llm-kernel-<ver>.txz + md5
  tests/                                # bats or python tests for scripts/ulk
```

### `ulk` CLI (the deep module, so the UI stays thin)

| Command | Does |
|---|---|
| `ulk status` | Unraid version, running `uname -r`, installed `/boot/vers/llm-*` sets with their checksums, the syslinux default, the NVIDIA state, and the matching release (or why there's none) |
| `ulk check` | `p2p-compat-check` plus the release lookup: is there a `<unraid version>` release whose manifest names this exact stock kernel? |
| `ulk install [--nvidia <drv>]` | Download the assets and check `SHA256SUMS` (and attestation where available). Assemble `bzroot` from **this server's** `/boot/bzroot` (needs the stock one, so it refuses if booted on a custom set and the stock files aren't present). Write `/boot/vers/llm-<unraid>/` with all five images and `.sha256` files. Add a syslinux entry (not the default). Write `settings.cfg`. |
| `ulk activate` / `ulk deactivate` | Make the LLM entry the syslinux default, or put stock back. Always back up `syslinux.cfg` first, and keep the last 5 backups. |
| `ulk rollback` | `deactivate` + note "reboot to finish". Never deletes files. |
| `ulk remove` | Remove the `/boot/vers/llm-*` sets and the syslinux entries (only when booted on stock) |
| `ulk boot-hook` | Runs from the `.plg` at every boot. If running our kernel, install the NVIDIA overlay (see below) and print a short status to the syslog. If on stock with a pending install, do nothing. |

Every action is idempotent, logs to `/var/log/unraid-llm-kernel.log`, and refuses (with a clear message) on any mismatch: Unraid version, stock kernel name, checksums, free flash space (needs about 1 GB for a full set).

### NVIDIA integration

- The stock nvidia-driver plugin stays installed and owns userspace. `ulk` sets its `driver_version` to the chosen `<drv>` while the server is booted on stock, so the stock plugin downloads the matching stock package into `packages/<linux ver>/`.
- At boot on our kernel, the stock plugin finds no release for our `uname -r`, but it does install the cached package. That gives userspace and firmware. Its modules land in the stock kernel's folder.
- `ulk boot-hook` runs after it, then:
  1. extracts `nvidia-open-<drv>-<uname>.tar.xz`;
  2. checks that the `modinfo -F version` of each module equals the installed userspace version (`nvidia-smi --version` or `/proc/driver/nvidia/version` after loading, or the package name);
  3. runs `depmod -a` and `modprobe nvidia`.
- **Verify the boot order.** Plugins install alphabetically by `.plg` name **(verify)**, so `nvidia-driver` runs before `unraid-llm-kernel`. If the stock plugin `modprobe`s before our modules exist, it fails quietly, and our hook loads them afterward. Check that nvidia-container-toolkit and the Docker runtime still come up. Use a delay or retry if Docker starts first.
- If the stock plugin's cache holds a different version than the pack, refuse to load and say what to fix.

### Unraid OS update guard

- Tools → Update OS doesn't offer documented hooks. Options, in order of preference:
  1. The plugin's own update check notices a new Unraid version has been staged (`/boot/changes.txt` changed while running) and runs `ulk deactivate` with a notification.
  2. The plugin's `Max` OS version attribute on its `<FILE>` entries (the plugin manager honors Min/Max for plugin downloads).
  3. A banner on the Settings page while a custom default is set.
- Test what Update OS does to `/boot/vers` and `syslinux.cfg` in the disposable VM (handoff 04) **before** choosing.

### Settings page

Show:
- current state (stock or LLM kernel, versions, P2P on or off with the kallsyms check);
- whether a matching release exists;
- the NVIDIA driver selector, listing only versions with a pack in that release;
- buttons for Install, Activate (next boot), Roll back, and Remove;
- a log tail.

Every destructive action has a confirmation dialog and says "takes effect after reboot". The plugin never reboots by itself.

## Steps

1. The `ulk` CLI with tests, using fixture trees: a fake `/boot` with stock files, a fake `syslinux.cfg`, and a local fake release server or fixtures for the asset index.
2. `.plg` + `build-plugin.sh` + the Settings page.
3. CI: build the plugin `.txz`, check the `.plg` XML and md5, run the tests, and publish the plugin assets on tags `plugin-<date>`.
4. VM tests (handoff 04's VM): install, boot, NVIDIA (if a GPU can be passed through, otherwise just the module install logic), update guard, rollback, remove. Record them in `docs/plugin-validation.md`.
5. Reference server, with the owner present: install through the plugin, compare with the manual install, and boot.
6. Prepare a CA listing: `LICENSE` (choose with the owner; the scripts can be MIT or GPL-2.0), `ca_profile.xml`, icon, support thread. Submit only with the owner's OK.

## Done when

On a fresh Unraid 7.4.1 VM, installing from the `.plg` URL, clicking Install and then Activate, and rebooting lands on `6.18.64-Unraid-llm` with the array up. Roll back + reboot lands on stock. Update OS with the plugin present doesn't leave the box booting a mismatched set. Issue #2 is closed.

## Don'ts

- Never overwrite stock `/boot/bzimage`, `/boot/bzroot` or the stock syslinux entry.
- Never reboot automatically.
- Never install on a release without an exact matching manifest.
- Never redistribute Lime or NVIDIA proprietary files.
- Don't submit to CA before the VM and reference server tests pass.
