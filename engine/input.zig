//! Keyboard input.
//!
//! Primary path: an in-window `virtio-keyboard` device, read as held-key state
//! (`up`/`down`/`left`/`right`/`fire` stay true while the key is down) so
//! movement is smooth. Fallback path: characters over the serial console
//! (`nextSerialAction`), which have no key-up events and so are reported as
//! one-shot actions.
//!
//! IMPORTANT QEMU note: the virtio-mmio transport defaults to *legacy* on
//! riscv-virt, where the modern queue registers do nothing. Launch QEMU with
//! `-global virtio-mmio.force-legacy=false` or no key ever arrives.

const uart = @import("uart.zig");

// ---- held-key state (from the virtio keyboard) ----
pub var up = false;
pub var down = false;
pub var left = false;
pub var right = false;
pub var fire = false;
/// Edge flag: set true for one poll when P is pressed. The reader clears it.
pub var toggle_overlay = false;

// ---- virtio split-virtqueue (one queue, for input events) ----
const VirtqDescriptor = extern struct { addr: u64, len: u32, flags: u16, next: u16 };
const VirtqAvailable = extern struct { flags: u16, idx: u16, ring: [queue_size]u16, used_event: u16 };
const VirtqUsedElem = extern struct { id: u32, len: u32 };
const VirtqUsed = extern struct { flags: u16, idx: u16, ring: [queue_size]VirtqUsedElem, avail_event: u16 };
const InputEvent = extern struct { kind: u16, code: u16, value: u32 };

const queue_size: u16 = 8;
var descriptors: [queue_size]VirtqDescriptor align(16) = undefined;
var available: VirtqAvailable align(16) = undefined;
var used: VirtqUsed align(16) = undefined;
var event_buffers: [queue_size]InputEvent align(8) = undefined;
var device_base: usize = 0;
var last_seen_used: u16 = 0;

// Linux input-event-codes for the keys we care about.
const key_w = 17;
const key_a = 30;
const key_s = 31;
const key_d = 32;
const key_space = 57;
const key_p = 25;
const key_up = 103;
const key_down = 108;
const key_left = 105;
const key_right = 106;

fn fence() void {
    asm volatile ("fence" ::: .{ .memory = true });
}
fn reg(offset: usize) *volatile u32 {
    return @ptrFromInt(device_base + offset);
}

/// Find and configure the virtio-keyboard device. Safe to call if absent
/// (then `poll` is a no-op and only the serial fallback works).
pub fn init() void {
    // Scan the virtio-mmio slots for a virtio-input device (device id 18).
    var slot: usize = 0;
    while (slot < 8) : (slot += 1) {
        const base = 0x10001000 + slot * 0x1000;
        const magic: *volatile u32 = @ptrFromInt(base + 0x00);
        const device_id: *volatile u32 = @ptrFromInt(base + 0x08);
        if (magic.* == 0x74726976 and device_id.* == 18) {
            device_base = base;
            break;
        }
    }
    if (device_base == 0) return;

    // Status handshake: ACK | DRIVER, then negotiate VERSION_1, then FEATURES_OK.
    reg(0x070).* = 0;
    reg(0x070).* = 1;
    reg(0x070).* = 1 | 2;
    reg(0x024).* = 0;
    reg(0x020).* = 0;
    reg(0x024).* = 1;
    reg(0x020).* = 1;
    reg(0x070).* = 1 | 2 | 8;

    // Set up queue 0 (the event queue): tell the device where our rings live.
    reg(0x030).* = 0; // QueueSel
    reg(0x038).* = queue_size; // QueueNum
    const desc_addr = @intFromPtr(&descriptors);
    const avail_addr = @intFromPtr(&available);
    const used_addr = @intFromPtr(&used);
    reg(0x080).* = @truncate(desc_addr);
    reg(0x084).* = @truncate(desc_addr >> 32);
    reg(0x090).* = @truncate(avail_addr);
    reg(0x094).* = @truncate(avail_addr >> 32);
    reg(0x0a0).* = @truncate(used_addr);
    reg(0x0a4).* = @truncate(used_addr >> 32);

    // Offer all 8 buffers to the device (device-writable: F_WRITE = flag 2).
    var i: u16 = 0;
    while (i < queue_size) : (i += 1) {
        descriptors[i] = .{ .addr = @intFromPtr(&event_buffers[i]), .len = 8, .flags = 2, .next = 0 };
        available.ring[i] = i;
    }
    available.flags = 0;
    available.idx = queue_size;
    used.flags = 0;
    used.idx = 0;
    last_seen_used = 0;

    fence();
    reg(0x044).* = 1; // QueueReady
    reg(0x070).* = 1 | 2 | 8 | 4; // ... | DRIVER_OK
    fence();
    reg(0x050).* = 0; // notify the device
}

/// Drain pending key events and update the held-key state. Call once per frame.
pub fn poll() void {
    if (device_base == 0) return;
    fence();
    while (last_seen_used != used.idx) {
        const id = used.ring[last_seen_used % queue_size].id;
        const event = event_buffers[id];
        if (event.kind == 1) { // EV_KEY
            const is_down = event.value != 0; // 1 = press, 2 = autorepeat, 0 = release
            switch (event.code) {
                key_w, key_up => up = is_down,
                key_s, key_down => down = is_down,
                key_a, key_left => left = is_down,
                key_d, key_right => right = is_down,
                key_space => fire = is_down,
                key_p => if (event.value == 1) {
                    toggle_overlay = true;
                },
                else => {},
            }
        }
        // Recycle the buffer back to the device.
        available.ring[available.idx % queue_size] = @intCast(id);
        fence();
        available.idx +%= 1;
        last_seen_used +%= 1;
    }
    fence();
    reg(0x064).* = reg(0x060).*; // ack interrupt
    reg(0x050).* = 0; // re-notify
}

/// One-shot actions decoded from the serial console (the fallback input path).
pub const Action = enum { up, down, left, right, fire, toggle };
var escape_state: u8 = 0; // 0 = normal, 1 = saw ESC, 2 = saw ESC[

/// Return the next decoded serial key action, or null. Handles the 3-byte
/// `ESC [ A..D` sequences that the arrow keys send.
pub fn nextSerialAction() ?Action {
    while (uart.readByte()) |byte| {
        if (escape_state == 1) {
            escape_state = if (byte == '[') 2 else 0;
            continue;
        }
        if (escape_state == 2) {
            escape_state = 0;
            return switch (byte) {
                'A' => .up,
                'B' => .down,
                'C' => .right,
                'D' => .left,
                else => continue,
            };
        }
        switch (byte) {
            0x1B => escape_state = 1,
            'w', 'W' => return .up,
            's', 'S' => return .down,
            'a', 'A' => return .left,
            'd', 'D' => return .right,
            ' ' => return .fire,
            'p', 'P' => return .toggle,
            else => {},
        }
    }
    return null;
}
