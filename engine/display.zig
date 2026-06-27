//! Software framebuffer + QEMU `ramfb` output, plus 2D drawing primitives.
//!
//! Rendering happens into an RGB565 *back buffer* — the pixel format a real SPI
//! TFT panel (e.g. ST7789/ILI9341) expects. `present()` then expands it into the
//! XRGB8888 *front buffer* that QEMU's ramfb device scans out to the window.
//! On real hardware you would DMA the RGB565 back buffer straight to the panel
//! and drop the front buffer / `present()` entirely.
//!
//! The display is square; its size is a compile-time build option
//! (`zig build -Dres=N`, default 128).

const config = @import("config");

/// Screen width in pixels.
pub const width: i32 = @intCast(config.res);
/// Screen height in pixels.
pub const height: i32 = @intCast(config.res);
const pixel_count: usize = config.res * config.res;

/// RGB565 back buffer — the real framebuffer. 8-byte aligned so `clear()` can
/// blank it with 64-bit stores.
var back_buffer: [pixel_count]u16 align(8) = undefined;

/// XRGB8888 front buffer at a fixed RAM address handed to ramfb.
const front_address: usize = 0x80100000;
const front_buffer: [*]volatile u32 = @ptrFromInt(front_address);

// ---- fw_cfg: how QEMU exposes the ramfb device ----
const fw_data: *volatile u8 = @ptrFromInt(0x10100000);
const fw_selector: *volatile u16 = @ptrFromInt(0x10100008);
const fw_dma: *volatile u64 = @ptrFromInt(0x10100010);

const RamfbSetup = extern struct {
    addr: u64,
    fourcc: u32,
    flags: u32,
    width: u32,
    height: u32,
    stride: u32,
};
const DmaCommand = extern struct { control: u32, length: u32, address: u64 };
var ramfb_setup: RamfbSetup = undefined;
var dma_command: DmaCommand = undefined;

fn selectFwCfgItem(key: u16) void {
    fw_selector.* = @byteSwap(key); // fw_cfg is big-endian
}
fn readFwByte() u8 {
    return fw_data.*;
}
fn readFwBe32() u32 {
    var value: u32 = 0;
    var i: u32 = 0;
    while (i < 4) : (i += 1) value = (value << 8) | readFwByte();
    return value;
}
fn readFwBe16() u16 {
    const high: u16 = readFwByte();
    const low: u16 = readFwByte();
    return (high << 8) | low;
}

/// Scan the fw_cfg file directory for "etc/ramfb" and return its selector key.
fn findRamfbKey() ?u16 {
    selectFwCfgItem(0x0019); // FW_CFG_FILE_DIR
    const file_count = readFwBe32();
    var i: u32 = 0;
    while (i < file_count) : (i += 1) {
        _ = readFwBe32(); // size
        const selector = readFwBe16();
        _ = readFwBe16(); // reserved
        var name: [56]u8 = undefined;
        var j: usize = 0;
        while (j < 56) : (j += 1) name[j] = readFwByte();
        const wanted = "etc/ramfb";
        var matches = true;
        var k: usize = 0;
        while (k < wanted.len) : (k += 1) {
            if (name[k] != wanted[k]) matches = false;
        }
        if (matches and name[wanted.len] == 0) return selector;
    }
    return null;
}

/// Initialise the display: find ramfb and point it at our front buffer.
/// Returns false if ramfb is unavailable (nothing will be shown).
pub fn init() bool {
    const key = findRamfbKey() orelse return false;
    ramfb_setup = .{
        .addr = @byteSwap(@as(u64, front_address)),
        .fourcc = @byteSwap(@as(u32, 0x34325258)), // 'XR24' = XRGB8888
        .flags = @byteSwap(@as(u32, 0)),
        .width = @byteSwap(@as(u32, @intCast(width))),
        .height = @byteSwap(@as(u32, @intCast(height))),
        .stride = @byteSwap(@as(u32, @intCast(width * 4))),
    };
    const control: u32 = (@as(u32, key) << 16) | 0x08 | 0x10; // SELECT | WRITE
    dma_command = .{
        .control = @byteSwap(control),
        .length = @byteSwap(@as(u32, 28)),
        .address = @byteSwap(@as(u64, @intFromPtr(&ramfb_setup))),
    };
    fw_dma.* = @byteSwap(@as(u64, @intFromPtr(&dma_command)));
    return true;
}

/// Pack 8-bit r/g/b (each 0..255) into an RGB565 value.
pub fn rgb(r: u8, g: u8, b: u8) u16 {
    return (@as(u16, r >> 3) << 11) | (@as(u16, g >> 2) << 5) | (b >> 3);
}

/// Set one pixel, clipped to the screen. `color` is RGB565.
pub fn pixel(x: i32, y: i32, color: u16) void {
    if (x < 0 or y < 0 or x >= width or y >= height) return;
    back_buffer[@as(usize, @intCast(y)) * config.res + @as(usize, @intCast(x))] = color;
}

/// Fill a `w`×`h` rectangle with `color`.
pub fn fillRect(x: i32, y: i32, w: i32, h: i32, color: u16) void {
    var row: i32 = 0;
    while (row < h) : (row += 1) {
        var col: i32 = 0;
        while (col < w) : (col += 1) pixel(x + col, y + row, color);
    }
}

/// Draw an 8×8 bitmap sprite (one byte per row, bit 7 = leftmost pixel) at the
/// top-left (x, y). `scale` 1 = 8×8, 2 = 16×16, etc.
pub fn blitSprite(rows: [8]u8, x: i32, y: i32, scale: i32, color: u16) void {
    var row: i32 = 0;
    while (row < 8) : (row += 1) {
        const bits = rows[@intCast(row)];
        var col: i32 = 0;
        while (col < 8) : (col += 1) {
            if ((bits >> @as(u3, @intCast(7 - col))) & 1 != 0) {
                if (scale == 1)
                    pixel(x + col, y + row, color)
                else
                    fillRect(x + col * scale, y + row * scale, scale, scale, color);
            }
        }
    }
}

/// Blank the back buffer to black.
///
/// Implemented as a tight inline-assembly store loop (three instructions per 8
/// bytes). Zig's `@memset` lowers to a byte-wise `memset` here (freestanding
/// ReleaseSmall) that costs ~75 instructions per pixel, and a plain volatile
/// loop also codegens poorly — so we hand-write it. `back_buffer` is 8-byte
/// aligned, and the resolution is even, so the byte count is a multiple of 8.
pub fn clear() void {
    var p = @intFromPtr(&back_buffer);
    const end = p + pixel_count * 2;
    asm volatile (
        \\1:
        \\  sd zero, 0(%[p])
        \\  addi %[p], %[p], 8
        \\  bltu %[p], %[e], 1b
        : [p] "+r" (p),
        : [e] "r" (end),
        : .{ .memory = true });
}

/// Expand the RGB565 back buffer into the XRGB8888 front buffer ramfb scans out.
/// QEMU-only: real hardware blits the RGB565 buffer to the panel directly.
pub fn present() void {
    var i: usize = 0;
    while (i < pixel_count) : (i += 1) {
        const c = back_buffer[i];
        const r: u32 = (c >> 11) & 0x1F;
        const g: u32 = (c >> 5) & 0x3F;
        const b: u32 = c & 0x1F;
        front_buffer[i] = ((r << 3) << 16) | ((g << 2) << 8) | (b << 3);
    }
}
