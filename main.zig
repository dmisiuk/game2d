//! SPACE SHOOTER 2D — entry point.
//!
//! Boots the bare-metal RISC-V target, brings up the engine (display, keyboard,
//! timer), then runs a fixed-rate game loop. All the reusable hardware code
//! lives in `engine/`; the game rules live in `game.zig`.
//!
//! Build & run (resolution is a knob: `zig build -Dres=96`):
//!   ./run.sh                 graphical window at 30 FPS
//!   ./run-mcu.sh [shift] [res]   simulate a slow/small MCU
//!
//! Controls: W A S D / arrow keys = move, SPACE = shoot (hold to auto-fire),
//!           P = toggle the FPS / MHZ / RAM / TIME overlay.

const uart = @import("engine/uart.zig");
const display = @import("engine/display.zig");
const input = @import("engine/input.zig");
const clock = @import("engine/clock.zig");
const profiler = @import("engine/profiler.zig");
const game = @import("game.zig");

/// Reset entry point. QEMU's `-bios none` jumps to 0x80000000, so this must be
/// the very first code in the image (pinned via `.text.boot` in the linker
/// script). It sets the stack pointer, then calls `main`.
export fn _start() linksection(".text.boot") callconv(.naked) noreturn {
    asm volatile ("la sp, __stack_top\ncall main");
}

export fn main() callconv(.c) noreturn {
    if (!display.init()) {
        uart.write("no ramfb — start QEMU with -device ramfb\r\n");
        while (true) {}
    }
    input.init();
    clock.init();
    game.init();
    clock.startFramePacer();
    profiler.start();

    while (true) {
        const work_sample = profiler.beginFrameSample();

        input.poll();
        if (input.toggle_overlay) {
            profiler.visible = !profiler.visible;
            input.toggle_overlay = false;
        }

        game.update();
        game.render();
        profiler.draw(game.elapsedSeconds());

        profiler.endFrameSample(work_sample); // measure work before the blit
        display.present();
        clock.waitNextFrame();
    }
}
