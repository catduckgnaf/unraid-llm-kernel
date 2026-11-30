#!/bin/bash
# Runs inside an ubuntu:24.04 container. Builds <linux>-Unraid-llm for the Unraid release whose
# images are mounted read-only at /src (bzroot, bzmodules, changes.txt), using only Lime's own
# inputs from that release (config, patches, md driver from bzmodules:/src/linux-*-Unraid) plus
# the kernel.org tarball of the same version and the OpenZFS version that release ships.
# Output: /w/<unraid version>/stage/{bzimage,bzroot,manifest.txt}. Safe to rerun.
set -euo pipefail
trap 'echo "FAILED at line $LINENO: $BASH_COMMAND (exit $?)"' ERR
SUFFIX=${SUFFIX:--Unraid-llm}
JOBS=${JOBS:-$(nproc)}
log(){ echo "== $(date -u +%H:%M:%S) $*"; }

log "deps"
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update
apt-get -qq install -y build-essential bc bison flex libssl-dev libelf-dev dwarves python3 cpio xz-utils zstd \
  kmod rsync curl ca-certificates autoconf automake libtool pkg-config uuid-dev libblkid-dev libudev-dev \
  libaio-dev libattr1-dev libtirpc-dev zlib1g-dev gawk squashfs-tools >/dev/null

VER=$(sed -n 's/^# Version \([^ ]*\).*/\1/p' /src/changes.txt)
[[ -n $VER ]] || { echo "cannot read Unraid version from changes.txt"; exit 1; }
R=/w/$VER; mkdir -p "$R"; cd "$R"
log "Unraid $VER"

# --- Lime's kernel inputs from this release's bzmodules (/usr) ---
rm -rf lime && unsquashfs -q -n -d lime /src/bzmodules src >/dev/null
LS=$(ls -d lime/src/linux-*-Unraid | head -1)
KVER=${LS##*/linux-}; KVER=${KVER%-Unraid}
STOCKREL=$KVER-Unraid
KREL=$KVER$SUFFIX
test -f "$LS/config"
ls "$LS"/*.patch >/dev/null
test -f "$LS/drivers/md/md_unraid.c"
log "Linux $KVER, Lime patches: $(ls "$LS"/*.patch | wc -l)"

# --- stock bzroot: split early/main, unpack main ---
rm -rf stock && mkdir -p stock/root
python3 - /src/bzroot stock <<'PY'
import sys
d=open(sys.argv[1],"rb").read(); out=sys.argv[2]
i=d.find(b"TRAILER!!!"); assert i>0, "no early cpio trailer"
j=i+10
while d[j]==0: j+=1
m=d[j:j+6]
kind="xz" if m.startswith(b"\xfd7zXZ\x00") else "zstd" if m[:4]==b"\x28\xb5\x2f\xfd" else "gzip" if m[:2]==b"\x1f\x8b" else None
assert kind, "unknown main compression "+m.hex()
open(out+"/early.cpio","wb").write(d[:j]); open(out+"/kind","w").write(kind)
open(out+"/main.c","wb").write(d[j:])
print("early",j,"bytes, main",kind)
PY
KIND=$(cat stock/kind)
case $KIND in xz) xz -dc;; zstd) zstd -dc;; gzip) gzip -dc;; esac < stock/main.c | (cd stock/root && cpio -idm --quiet --no-absolute-filenames)
rm -f stock/main.c
test -d "stock/root/lib/modules/$STOCKREL"
ZFSV=$(modinfo -F version "stock/root/lib/modules/$STOCKREL/extra/zfs.ko.xz")
ZFS=${ZFSV%%-*}
NSTOCK=$(find "stock/root/lib/modules/$STOCKREL" -name '*.ko*' | wc -l)
log "stock modules $NSTOCK, ZFS $ZFSV"

# --- kernel.org source, verified ---
MAJ=${KVER%%.*}
mkdir -p dl; cd dl
[[ -f linux-$KVER.tar.xz ]] || curl -fsSLO "https://cdn.kernel.org/pub/linux/kernel/v$MAJ.x/linux-$KVER.tar.xz"
curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v$MAJ.x/sha256sums.asc" | grep " linux-$KVER.tar.xz\$" | sha256sum -c -
KSHA=$(sha256sum linux-$KVER.tar.xz | cut -c1-64)
[[ -f zfs-$ZFS.tar.gz ]] || curl -fsSLO "https://github.com/openzfs/zfs/releases/download/zfs-$ZFS/zfs-$ZFS.tar.gz"
ZSHA=$(sha256sum zfs-$ZFS.tar.gz | cut -c1-64)
cd "$R"

# --- configure ---
rm -rf linux && mkdir linux && tar -xf dl/linux-$KVER.tar.xz -C linux --strip-components=1
cd linux
for p in $(ls "$R/$LS"/*.patch | sort); do patch -p1 --no-backup-if-mismatch -s < "$p"; done
cp "$R/$LS"/drivers/md/*.c "$R/$LS"/drivers/md/*.h drivers/md/
# our own patches on top of Lime's (Linux 7.5 Intel Xeon P2PDMA, DRM 8 TiB mmap range); each must apply cleanly
EXTRA=""
for p in $(ls /patches/*.patch 2>/dev/null | sort); do
  patch -p1 --forward --dry-run -s < "$p" >/dev/null || { echo "extra patch does not apply: $(basename "$p")"; exit 1; }
  patch -p1 --forward --no-backup-if-mismatch -s < "$p"; EXTRA="$EXTRA $(basename "$p")"
done
log "extra patches:${EXTRA:- none}"
cp "$R/$LS/config" .config
scripts/config --set-str LOCALVERSION "$SUFFIX" --enable PCI_P2PDMA --enable DMABUF_MOVE_NOTIFY --enable HSA_AMD_P2P
make -s olddefconfig
[[ $(make -s kernelrelease) == "$KREL" ]]
grep -qx CONFIG_PCI_P2PDMA=y .config
grep -qx CONFIG_DMABUF_MOVE_NOTIFY=y .config
grep -qx CONFIG_MD_UNRAID=y .config
# nothing Lime builds in or as a module may be lost
lost=$(comm -23 <(grep -E '=(y|m)$' "$R/$LS/config" | sort) <(grep -E '=(y|m)$' .config | sort) | grep -vE '^CONFIG_(CC_|GCC_|AS_|LD_|PAHOLE_|RUSTC_|RUST_IS_AVAILABLE|CLANG_|TOOLS_SUPPORT|HAVE_|ARCH_SUPPORTS|LOCALVERSION)' || true)
[[ -z $lost ]] || { echo "config options lost vs Lime:"; echo "$lost"; exit 1; }
diff <(grep -v '^#' "$R/$LS/config" | grep . | sort) <(grep -v '^#' .config | grep . | sort) > "$R/config.diff" || true

# --- build ---
log "build kernel -j$JOBS"
make -s -j"$JOBS" bzImage modules
rm -rf "$R/out" && mkdir -p "$R/out"
make -s INSTALL_MOD_PATH="$R/out" INSTALL_MOD_STRIP=1 modules_install
cp arch/x86/boot/bzImage "$R/out/bzimage"
cd "$R"
log "build ZFS $ZFS"
rm -rf zfs && mkdir zfs && tar -xzf dl/zfs-$ZFS.tar.gz -C zfs --strip-components=1
(cd zfs && ./configure -q --with-config=kernel --with-linux="$R/linux" --with-linux-obj="$R/linux" >/dev/null && make -s -j"$JOBS")
M="$R/out/lib/modules/$KREL"
mkdir -p "$M/extra"
for m in $(find zfs/module -name zfs.ko -o -name spl.ko); do strip --strip-debug "$m"; xz -f -k --check=crc32 --lzma2=dict=1MiB "$m"; cp "$m.xz" "$M/extra/"; done
# NVIDIA open kernel modules, same version as the stock nvidia-driver package that supplies userspace
NVCOUNT=0; NVSHA=""
if [[ -n ${NV_VER:-} ]]; then
  log "build NVIDIA open modules $NV_VER"
  [[ -f dl/nvidia-$NV_VER.tar.gz ]] || curl -fsSL -o dl/nvidia-$NV_VER.tar.gz "https://github.com/NVIDIA/open-gpu-kernel-modules/archive/refs/tags/$NV_VER.tar.gz"
  NVSHA=$(sha256sum dl/nvidia-$NV_VER.tar.gz | cut -c1-64)
  rm -rf nv && mkdir nv && tar -xzf dl/nvidia-$NV_VER.tar.gz -C nv --strip-components=1
  make -s -C nv modules SYSSRC="$R/linux" SYSOUT="$R/linux" -j"$JOBS" > "$R/nvidia-build.log" 2>&1 || { tail -40 "$R/nvidia-build.log"; exit 1; }
  mkdir -p "$M/kernel/drivers/video"
  for k in nvidia nvidia-uvm nvidia-modeset nvidia-drm nvidia-peermem; do
    f=nv/kernel-open/$k.ko; test -f "$f"
    [[ $(modinfo -F version "$f") == "$NV_VER" ]]
    [[ $(modinfo -F vermagic "$f" | awk '{print $1}') == "$KREL" ]]
    strip --strip-debug "$f"; xz -f --check=crc32 --lzma2=dict=1MiB -c "$f" > "$M/kernel/drivers/video/$k.ko.xz"
    NVCOUNT=$((NVCOUNT+1))
  done
fi
rm -f "$M/build" "$M/source"
depmod -b "$R/out" "$KREL"

# --- checks ---
NOUT=$(find "$M" -name '*.ko*' | wc -l)
NBASE=$((NOUT - NVCOUNT))
(( NBASE >= NSTOCK - 3 && NBASE <= NSTOCK + 3 )) || { echo "module count $NBASE (+$NVCOUNT nvidia) vs stock $NSTOCK"; exit 1; }
if [[ $EXTRA == *xeon* ]] && ! grep -q p2pdma_intel_cpu_ids linux/System.map; then echo "warning: p2pdma_intel_cpu_ids not in System.map (may be folded); patch was applied"; fi
MD=$(find "$M" -name 'md-mod.ko*' | head -1); test -n "$MD"
[[ $(xz -dc "$MD" | grep -ac unraidd) -gt 0 ]]
for k in "$MD" "$M/extra/zfs.ko.xz" "$M/extra/spl.ko.xz"; do [[ $(modinfo -F vermagic "$k" | awk '{print $1}') == "$KREL" ]]; done
grep -q ' pci_p2pdma_add_resource$' linux/System.map

# --- assemble bzroot from the stock one ---
log "assemble bzroot"
rm -rf "stock/root/lib/modules/$STOCKREL"
cp -a "$M" stock/root/lib/modules/
ln -s "/usr/src/linux-$KVER-Unraid" "stock/root/lib/modules/$KREL/build"
(cd stock/root && find . -print0 | LC_ALL=C sort -z | cpio -o -0 -H newc --quiet) > stock/main.cpio
case $KIND in xz) xz --check=crc32 -9 -T0 -c;; zstd) zstd -q -19 -T0 -c;; gzip) gzip -9 -c;; esac < stock/main.cpio > stock/main.cpio.c
rm -rf stage && mkdir stage
cat stock/early.cpio stock/main.cpio.c > stage/bzroot
cp out/bzimage stage/bzimage
rm -rf stock/root stock/main.cpio stock/main.cpio.c

cat > stage/manifest.txt <<EOF
unraid_version=$VER
kernel_release=$KREL
stock_kernel=$STOCKREL
linux_tarball=linux-$KVER.tar.xz sha256=$KSHA (checked against kernel.org sha256sums.asc)
lime_inputs=bzmodules:/src/linux-$KVER-Unraid ($(ls "$LS"/*.patch | xargs -n1 basename | tr '\n' ' '))
zfs=$ZFSV tarball zfs-$ZFS.tar.gz sha256=$ZSHA
extra_patches=${EXTRA:- none}
nvidia_open=${NV_VER:-none}${NV_VER:+ tarball sha256=$NVSHA}
modules=$NOUT (stock $NSTOCK, nvidia $NVCOUNT)
config_changes=PCI_P2PDMA=y DMABUF_MOVE_NOTIFY=y HSA_AMD_P2P=y LOCALVERSION=$SUFFIX
compiler=$(gcc --version | head -1)
built=$(date -u +%FT%TZ)
bzimage_sha256=$(sha256sum stage/bzimage | cut -c1-64)
bzroot_sha256=$(sha256sum stage/bzroot | cut -c1-64)
EOF
cat stage/manifest.txt
log "BUILD_OK $KREL"
