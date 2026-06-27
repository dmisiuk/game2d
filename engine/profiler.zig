//! On-screen performance/resource overlay (toggle with P): FPS, approximate CPU
//! clock needed, RAM use, and elapsed time.
//!
//! The CPU metric is derived from the retired-instruction counter (`minstret`)
//! sampled around each frame's work (excluding the QEMU-only `present()` blit).
//! Caveat: QEMU's instruction counter is generous on framebuffer stores, and the
//! number assumes 1 instruction per cycle, so the "MHZ" value reads HIGH relative
//! to real silicon — treat it as a relative gauge (it is consistent with QEMU's
//! own `-icount` throttling) rather than an exact hardware figure.

const display = @import("display.zig");
const text = @import("text.zig");
const clock = @import("clock.zig");

/// Whether the overlay is drawn.
pub var visible = true;

// Values shown on screen, refreshed once per second.
var fps_value: u32 = 0;
var instr_per_frame: u32 = 0;

// Accumulators for the current one-second window.
var frames_this_second: u32 = 0;
var instructions_this_second: u64 = 0;
var window_start_tick: u64 = 0;

/// Real-hardware RAM estimate (KB): RGB565 framebuffer + ~16 KB stack + a little
/// state. Excludes the QEMU-only XRGB front buffer (real HW uses display GRAM).
const ram_kb: u32 = (@as(u32, @intCast(display.width)) * @as(u32, @intCast(display.height)) * 2 + 18432) / 1024;

fn retiredInstructions() u64 {
    return asm volatile ("csrr %[x], minstret"
        : [x] "=r" (-> u64),
    );
}

/// Call once before the main loop.
pub fn start() void {
    window_start_tick = clock.ticks();
}

/// Capture the instruction counter at the start of a frame's work.
pub fn beginFrameSample() u64 {
    return retiredInstructions();
}

/// Record a frame's work (instructions since `sample_start`) and, once per
/// second, refresh the displayed FPS and per-frame instruction count.
pub fn endFrameSample(sample_start: u64) void {
    frames_this_second += 1;
    instructions_this_second += retiredInstructions() -% sample_start;
    if (clock.ticks() -% window_start_tick >= clock.tick_hz) {
        fps_value = frames_this_second;
        instr_per_frame = if (frames_this_second > 0)
            @intCast(instructions_this_second / frames_this_second)
        else
            0;
        frames_this_second = 0;
        instructions_this_second = 0;
        window_start_tick = clock.ticks();
    }
}

/// Draw the overlay (bottom-left). `elapsed_seconds` is the game timer.
pub fn draw(elapsed_seconds: u32) void {
    if (!visible) return;
    const y = display.height - 28;
    text.drawLabeled("FPS ", fps_value, 3, y, 0x07E0); // green
    text.drawLabeled("MHZ ", instr_per_frame * 30 / 1_000_000, 3, y + 7, 0xFFE0); // yellow
    text.drawLabeled("RAM ", ram_kb, 3, y + 14, 0xFFFF); // white (KB)
    text.drawLabeled("TIME ", elapsed_seconds, 3, y + 21, 0x07FF); // cyan (seconds)
}
