#!/bin/bash
# Install or update the auto-kernel scripts on an Unraid server. Safe to rerun.
#   bash install.sh             install scripts + cron; auto-build stays OFF
#   bash install.sh --auto      also turn on automatic builds after an Unraid OS update
#   bash install.sh --remove    remove cron and scripts (boot entries and /boot/vers sets are left alone)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=/boot/config/llm-kernel
CRON=/boot/config/plugins/dynamix/llm-kernel.cron
[[ -f /etc/unraid-version ]] || { echo "not an Unraid server"; exit 1; }

if [[ ${1:-} == --remove ]]; then
  rm -f "$CRON"; /usr/local/sbin/update_cron
  rm -rf "$DEST"
  echo "removed (any /boot/vers/llm-* sets and syslinux entries were kept)"; exit 0
fi

mkdir -p "$DEST"
cp "$HERE"/llm-kernel-inner.sh "$HERE"/llm-kernel-build.sh "$HERE"/llm-kernel-follow.sh "$DEST/"
mkdir -p "$DEST/patches"; rm -f "$DEST"/patches/*.patch; cp "$HERE"/patches/*.patch "$DEST/patches/"
cp "$HERE"/llm-kernel.cron "$CRON"
/usr/local/sbin/update_cron
[[ ${1:-} == --auto ]] && touch "$DEST/auto-build"
echo "installed to $DEST; cron: $CRON; auto-build: $([[ -f $DEST/auto-build ]] && echo on || echo off)"
echo "first run of the follower (changes nothing unless the boot default is wrong):"
bash "$DEST/llm-kernel-follow.sh" && echo ok
