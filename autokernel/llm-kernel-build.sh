#!/bin/bash
# Build and stage the LLM kernel for the Unraid release currently at the top of /boot.
#   llm-kernel-build.sh stage    build, then write /boot/vers/llm-<ver>/ and let the follower pick it
#   llm-kernel-build.sh dryrun   build only (output in $WORK/<ver>/stage), touch nothing on /boot
# Never edits syslinux.cfg itself and never reboots.
set -euo pipefail
MODE=${1:-stage}
HERE=/boot/config/llm-kernel
WORK=${WORK:-/mnt/cache/kbuild/auto}
CPUS=${CPUS:-$(lscpu -p=CPU,NODE | awk -F, '!/^#/ && $2==1 {print $1}' | paste -sd,)}
LOGDIR=$WORK/logs; mkdir -p "$LOGDIR"
exec 9>/var/lock/llm-kernel-build.lock
flock -n 9 || { echo "a build is already running"; exit 0; }

notify(){ /usr/local/emhttp/webGui/scripts/notify -e "LLM kernel" -s "$1" -d "$2" -i "${3:-normal}" >/dev/null 2>&1 || true; }
VER=$(sed -n 's/^# Version \([^ ]*\).*/\1/p' /boot/changes.txt)
TOPSHA=$(cut -c1-64 /boot/bzmodules.sha256)
LOG=$LOGDIR/build-$VER-$(date +%Y%m%d-%H%M%S).log
echo "$TOPSHA" > "$WORK/.building"
logger -t llm-kernel "building for Unraid $VER ($MODE), log $LOG"
[[ $MODE == stage ]] && notify "Building LLM kernel for Unraid $VER" "About 15 minutes. The boot default stays on stock until it is ready."

docker info >/dev/null 2>&1 || { echo "docker not running"; rm -f "$WORK/.building"; exit 1; }
# the release files at the top of /boot must be complete and intact before we read them
for f in bzimage bzroot bzmodules bzfirmware bzroot-gui; do
  [[ $(sha256sum "/boot/$f" | cut -c1-64) == $(cut -c1-64 "/boot/$f.sha256") ]] || { echo "/boot/$f does not match its .sha256"; rm -f "$WORK/.building"; exit 1; }
done

# NVIDIA: build open modules for the driver version the stock nvidia-driver plugin is set to, if Unraid
# publishes that version for this release's stock kernel (its package supplies userspace and GSP firmware).
STOCKK=$(grep -a -m1 -oE '[0-9]+\.[0-9]+\.[0-9]+-Unraid' /boot/bzimage)
NVCFG=/boot/config/plugins/nvidia-driver/settings.cfg
NV_VER=""
if [[ -f /boot/config/plugins/nvidia-driver.plg && -f $NVCFG && -z ${NO_NVIDIA:-} ]]; then
  want=$(sed -n 's/^driver_version=//p' "$NVCFG")
  avail=$(curl -fsSL "https://api.github.com/repos/unraid/unraid-nvidia-driver/releases/tags/$STOCKK" | jq -r '.assets[].name' 2>/dev/null \
          | sed -nE "s/^nvidia-([0-9.]+)-$STOCKK-1\.txz$/\1/p" | sort -V || true)
  if [[ $want =~ ^[0-9.]+$ ]] && grep -qx "$want" <<<"$avail"; then NV_VER=$want
  elif [[ $want == latest* && -n $avail ]]; then NV_VER=$(tail -1 <<<"$avail"); fi
  [[ -n $NV_VER ]] || notify "LLM kernel: building without NVIDIA" "nvidia-driver is set to '$want', which has no package for $STOCKK" warning
fi
mkdir -p "$HERE/patches"
set +e
docker run --rm --name llm-kernel-build --cpuset-cpus="$CPUS" --cpu-shares=256 \
  -e JOBS="$(echo "$CPUS" | tr ',' '\n' | wc -l)" -e NV_VER="$NV_VER" -v "$HERE/patches":/patches:ro \
  -v /boot/bzroot:/src/bzroot:ro -v /boot/bzmodules:/src/bzmodules:ro -v /boot/changes.txt:/src/changes.txt:ro \
  -v "$WORK":/w -v "$HERE/llm-kernel-inner.sh":/inner.sh:ro \
  ubuntu:24.04 bash /inner.sh > "$LOG" 2>&1
rc=$?
set -e
rm -f "$WORK/.building"
if (( rc != 0 )) || ! grep -q BUILD_OK "$LOG"; then
  logger -t llm-kernel "build FAILED for $VER ($MODE), see $LOG"
  if [[ $MODE == stage ]]; then
    echo "$TOPSHA" > "$WORK/.failed"
    notify "LLM kernel build failed for Unraid $VER" "The boot default stays on stock. Log: $LOG" alert
  else
    notify "LLM kernel test build failed for Unraid $VER" "Dry run only, nothing on /boot changed. Log: $LOG" warning
  fi
  exit 1
fi
if [[ $MODE == stage ]]; then rm -f "$WORK/.failed"; fi
S=$WORK/$VER/stage
[[ $MODE == dryrun ]] && { echo "dry run OK: $S"; cat "$S/manifest.txt"; exit 0; }

# The release on the flash must not have changed during the build.
[[ $(cut -c1-64 /boot/bzmodules.sha256) == "$TOPSHA" ]] || { logger -t llm-kernel "release changed during build; discarding"; exit 1; }
NAME=llm-$VER
T=/boot/vers/$NAME.tmp; D=/boot/vers/$NAME
rm -rf "$T"; mkdir -p "$T"
cp "$S/bzimage" "$S/bzroot" "$S/manifest.txt" "$T/"
for f in bzmodules bzfirmware bzroot-gui; do cp "/boot/$f" "/boot/$f.sha256" "$T/"; done
for f in bzimage bzroot; do sha256sum "$T/$f" | cut -c1-64 > "$T/$f.sha256"; done
sync
for f in bzimage bzroot bzmodules bzfirmware bzroot-gui; do
  [[ $(sha256sum "$T/$f" | cut -c1-64) == $(cut -c1-64 "$T/$f.sha256") ]] || { echo "checksum mismatch $f"; exit 1; }
done
grep kernel_release "$S/manifest.txt" | cut -d= -f2 > "$T/kernel_release"
# NVIDIA userspace: put the matching stock package in the plugin's cache and pin the plugin to that version,
# so the plugin installs it at boot (it can't download for our kernel name) and modprobes our modules.
if [[ -n $NV_VER ]]; then
  PK=/boot/config/plugins/nvidia-driver/packages/${STOCKK%%-*}; F=nvidia-$NV_VER-$STOCKK-1.txz
  U=https://github.com/unraid/unraid-nvidia-driver/releases/download/$STOCKK/$F
  mkdir -p "$PK"
  if [[ ! -f $PK/$F ]]; then
    if curl -fsSL -o "$PK/$F.part" "$U" && curl -fsSL -o "$PK/$F.md5" "$U.md5" \
       && [[ $(md5sum "$PK/$F.part" | cut -c1-32) == $(cut -c1-32 "$PK/$F.md5") ]]; then
      mv "$PK/$F.part" "$PK/$F"
    else
      rm -f "$PK/$F.part" "$PK/$F.md5"
      notify "LLM kernel: NVIDIA package download failed" "$F could not be fetched; the kernel is staged but NVIDIA won't load" warning
    fi
  fi
  if [[ -f $PK/$F ]]; then
    find "$PK" -maxdepth 1 -type f \( -name '*.txz' -o -name '*.md5' \) ! -name "$F" ! -name "$F.md5" -delete
    sed -i "s/^driver_version=.*/driver_version=$NV_VER/" "$NVCFG"
    echo "$NV_VER" > "$T/nvidia_version"
  fi
fi
echo "$TOPSHA" > "$T/source_bzmodules.sha256"
rm -rf "$D"; mv "$T" "$D"; sync
logger -t llm-kernel "staged $D"
bash "$HERE/llm-kernel-follow.sh"
notify "LLM kernel ready for Unraid $VER" "$(cat "$D/kernel_release") is staged and set as the boot default. Reboot to use it."
