//! Timekeeping and frame pacing via the RISC-V CLINT machine timer.
//!
//! The frame rate is capped to 30 FPS by sleeping with `wfi` (wait-for-
//! interrupt) until a timer deadline, rather than busy-waiting. A busy-wait
//! paces *virtual* time, which under QEMU's `-icount` races ahead of real time
//! and makes the game run too fast on a simulated slow CPU. `wfi` makes the core
//! genuinely idle, so QEMU aligns virtual time to the wall clock — correct speed
//! on both real and throttled runs, and it's how you'd save power on hardware.

/// Free-running timer, `tick_hz` ticks per second.
const mtime: *volatile u64 = @ptrFromInt(0x0200BFF8);
/// Timer compare register; an interrupt becomes pending when mtime >= mtimecmp.
const mtimecmp: *volatile u64 = @ptrFromInt(0x02004000);

/// CLINT timer frequency on QEMU's `virt` board.
pub const tick_hz: u64 = 10_000_000;
const frame_ticks: u64 = tick_hz / 30;

var frame_deadline: u64 = 0;

/// Enable the machine timer interrupt in `mie` so `wfi` will wake on it. We
/// leave `mstatus.MIE` = 0, so the interrupt is never actually taken — no trap
/// handler is needed, `wfi` simply returns when the timer is pending.
pub fn init() void {
    asm volatile ("csrs mie, %[bit]"
        :
        : [bit] "r" (@as(usize, 1) << 7), // MTIE
    );
}

/// Current timer value.
pub fn ticks() u64 {
    return mtime.*;
}

/// Whole seconds elapsed since a previously captured `ticks()` value.
pub fn secondsSince(start: u64) u32 {
    return @intCast((mtime.* -% start) / tick_hz);
}

/// Start the frame pacer (call once before the main loop).
pub fn startFramePacer() void {
    frame_deadline = mtime.*;
}

/// Sleep until the next 30 FPS frame boundary.
pub fn waitNextFrame() void {
    frame_deadline += frame_ticks;
    if (mtime.* > frame_deadline) frame_deadline = mtime.* + frame_ticks; // never fall behind
    while (mtime.* < frame_deadline) {
        mtimecmp.* = frame_deadline;
        asm volatile ("wfi");
    }
}
