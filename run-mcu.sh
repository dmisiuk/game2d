#!/usr/bin/env bash
# SPACE SHOOTER 2D on SIMULATED tiny hardware. Usage: ./run-mcu.sh [SHIFT] [RES]
#   SHIFT = CPU speed, 2^SHIFT virtual ns/instruction:
#       6 ~16MHz   7 ~8MHz   8 ~4MHz   9 ~2MHz   10 ~1MHz
#   RES   = square resolution (default 96). Cost & RAM scale ~RES^2.
#
# The "1 MHz, 64 KB" target:  ./run-mcu.sh 10 96   (watch the overlay).
# The overlay shows FPS / MHZ (~min clock for 30fps @1 IPC, incl. QEMU blit) /
# RAM (KB, real-HW est.: RGB565 buffer + 16 KB stack, no z-buffer) / TIME.
#
# (-m 4M is QEMU's device-tree floor, not the game; the game's real footprint is
# the RAM number on screen.)
#
# Controls: click the window, then W A S D / arrows = move, SPACE = shoot.
set -e
export PATH="$HOME/.nix-profile/bin:/nix/var/nix/profiles/default/bin:$PATH"
cd "$(dirname "$0")"
SHIFT="${1:-10}"
RES="${2:-96}"
zig build -Dres="$RES"
echo ">>> simulating: 4 MB RAM, CPU icount shift=$SHIFT, resolution ${RES}x${RES}"
exec qemu-system-riscv64 -M virt -bios none \
  -global virtio-mmio.force-legacy=false \
  -m 4M \
  -icount shift="$SHIFT",sleep=on \
  -device ramfb \
  -device virtio-keyboard-device \
  -display cocoa,zoom-to-fit=on \
  -kernel zig-out/bin/kernel.elf
