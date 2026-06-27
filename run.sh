#!/usr/bin/env bash
# SPACE SHOOTER 2D — graphical window (default 128x128, set with -Dres=N).
# Controls (CLICK THE WINDOW FIRST for keyboard focus):
#   W A S D  or  ARROW KEYS = move,   SPACE = shoot (hold to auto-fire).
#   P = toggle the FPS / MHZ / RAM / TIME overlay.
#   Lives at 0 = GAME OVER -> press SPACE to restart.
# Quit: close the window or Ctrl-C here.
set -e
export PATH="$HOME/.nix-profile/bin:/nix/var/nix/profiles/default/bin:$PATH"
cd "$(dirname "$0")"
zig build
exec qemu-system-riscv64 -M virt -bios none \
  -global virtio-mmio.force-legacy=false \
  -device ramfb \
  -device virtio-keyboard-device \
  -display cocoa,zoom-to-fit=on \
  -kernel zig-out/bin/kernel.elf
