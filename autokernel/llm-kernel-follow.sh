#!/bin/bash
# Keeps the syslinux default pointed at a custom kernel set built for the Unraid release at the top
# of /boot, or at stock "Unraid OS" when none matches. Starts a build when a new release appears.
# Runs from cron every 2 minutes. Only edits syslinux.cfg when something must change (backup first).
set -uo pipefail
HERE=/boot/config/llm-kernel
WORK=${WORK:-/mnt/cache/kbuild/auto}
CFG=/boot/syslinux/syslinux.cfg
STOCK_LABEL="Unraid OS"
exec 8>/var/lock/llm-kernel-follow.lock
flock -n 8 || exit 0
log(){ logger -t llm-kernel "$*"; }
notify(){ /usr/local/emhttp/webGui/scripts/notify -e "LLM kernel" -s "$1" -d "$2" -i "${3:-normal}" >/dev/null 2>&1 || true; }

[[ -f $HERE/disabled ]] && exit 0                 # touch this file to stop all automatic changes
[[ -d /boot/unRAIDServer ]] && exit 0              # an Unraid OS update is being unpacked right now
[[ -f /boot/bzmodules.sha256 && -f /boot/bzimage.sha256 ]] || exit 0
TOPSHA=$(cut -c1-64 /boot/bzmodules.sha256)
TOPKSHA=$(cut -c1-64 /boot/bzimage.sha256)
VER=$(sed -n 's/^# Version \([^ ]*\).*/\1/p' /boot/changes.txt)

complete(){ local d=$1 f; for f in bzimage bzroot bzmodules bzfirmware bzroot-gui; do [[ -f $d/$f && -f $d/$f.sha256 ]] || return 1; done; }
# a set matches when it carries this release's bzmodules and a non-stock kernel
target=""
for d in /boot/vers/llm-* /boot/vers/p2p; do
  [[ -d $d && $d != *.tmp ]] || continue
  complete "$d" || continue
  [[ $(cut -c1-64 "$d/bzmodules.sha256") == "$TOPSHA" ]] || continue
  [[ $(cut -c1-64 "$d/bzimage.sha256") != "$TOPKSHA" ]] || continue
  target=$d; [[ $d == /boot/vers/llm-* ]] && break
done

current_default(){ awk '/^label /{l=substr($0,7)} /^[[:space:]]*menu default[[:space:]]*$/{print l; exit}' "$CFG"; }
write_cfg(){ # $1 = new content file
  cmp -s "$1" "$CFG" && { rm -f "$1"; return; }
  cp "$CFG" "$CFG.bak-llm-$(date +%Y%m%d-%H%M%S)"
  ls -1t "$CFG".bak-llm-* 2>/dev/null | tail -n +6 | xargs -r rm -f
  cat "$1" > "$CFG"; rm -f "$1"; sync
}
set_default(){ # $1 = label
  local tmp; tmp=$(mktemp)
  awk -v L="$1" '/^[[:space:]]*menu default[[:space:]]*$/{next} {print} $0=="label " L {print "  menu default"}' "$CFG" > "$tmp"
  grep -qx "label $1" "$tmp" || { rm -f "$tmp"; log "no syslinux label '$1'"; return 1; }
  write_cfg "$tmp"
}

if [[ -n $target ]]; then
  name=${target##*/}
  krel=$(cat "$target/kernel_release" 2>/dev/null || echo custom)
  label=$(awk -v k="kernel /vers/$name/bzimage" '/^label /{l=substr($0,7)} $1=="kernel" && $0 ~ k {print l; exit}' "$CFG")
  if [[ -z $label ]]; then
    label="Unraid OS LLM kernel $VER ($krel)"
    extra=$(awk -v s="label $STOCK_LABEL" '$0==s{f=1;next} f && $1=="append"{sub(/^[[:space:]]*append[[:space:]]*/,""); gsub(/initrd=[^ ]*/,""); print; exit}' "$CFG" | xargs)
    tmp=$(mktemp)
    awk -v L="$label" -v N="$name" -v X="$extra" '
      /^label Memtest86\+/ && !done {print "label " L; print "  kernel /vers/" N "/bzimage"; print "  append initrd=/vers/" N "/bzroot " (X ? X " " : "") "unraidvers=" N; done=1}
      {print}
      END{if(!done){print "label " L; print "  kernel /vers/" N "/bzimage"; print "  append initrd=/vers/" N "/bzroot " (X ? X " " : "") "unraidvers=" N}}' "$CFG" > "$tmp"
    write_cfg "$tmp"; log "added boot entry '$label'"
  fi
  if [[ $(current_default) != "$label" ]]; then
    set_default "$label" && { log "boot default -> '$label'"; notify "Boot default: $label" "Next reboot uses $krel for Unraid $VER."; }
  fi
  exit 0
fi

# no matching custom set: boot stock, and build one if allowed
if [[ $(current_default) != "$STOCK_LABEL" ]]; then
  set_default "$STOCK_LABEL" && { log "no custom kernel for Unraid $VER; boot default -> stock"; notify "Boot default: stock Unraid $VER" "No LLM kernel matches this release yet." warning; }
fi
[[ -f $HERE/auto-build ]] || exit 0
[[ -f $WORK/.failed && $(cat "$WORK/.failed") == "$TOPSHA" ]] && exit 0
pgrep -f "llm-kernel-build.sh" >/dev/null && exit 0
docker info >/dev/null 2>&1 || exit 0
log "starting build for Unraid $VER"
nohup bash "$HERE/llm-kernel-build.sh" stage >/dev/null 2>&1 &
