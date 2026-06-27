//! 16550 UART driver — serial console for boot/debug messages and an optional
//! fallback keyboard input path.
//!
//! On QEMU's RISC-V `virt` board the UART registers live at 0x10000000. This is
//! the headless/serial path; the in-window keyboard is driven by `input.zig`.

/// Transmit/receive holding register (write to send, read to receive).
const data_register: *volatile u8 = @ptrFromInt(0x10000000);
/// Line status register; bit 0 = "receiver has a byte ready".
const status_register: *volatile u8 = @ptrFromInt(0x10000005);

/// Send a single byte over the serial port.
pub fn writeByte(byte: u8) void {
    data_register.* = byte;
}

/// Send a string over the serial port.
pub fn write(message: []const u8) void {
    for (message) |byte| data_register.* = byte;
}

/// Read one byte if the receiver has data ready, otherwise return null.
/// Non-blocking.
pub fn readByte() ?u8 {
    if ((status_register.* & 0x01) != 0) return data_register.*;
    return null;
}
