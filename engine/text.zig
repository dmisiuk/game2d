//! 3×5 bitmap font with text and number rendering, drawn through `display`.
//!
//! Each glyph is five rows of three bits (bit 2 = leftmost pixel), the same
//! format as a tiny HUD font. Only the letters actually used by the game/overlay
//! are filled in; the rest render blank.

const display = @import("display.zig");

const digit_glyphs = [10][5]u8{
    .{ 7, 5, 5, 5, 7 }, .{ 2, 6, 2, 2, 7 }, .{ 7, 1, 7, 4, 7 }, .{ 7, 1, 7, 1, 7 }, .{ 5, 5, 7, 1, 1 },
    .{ 7, 4, 7, 1, 7 }, .{ 7, 4, 7, 5, 7 }, .{ 7, 1, 2, 2, 2 }, .{ 7, 5, 7, 5, 7 }, .{ 7, 5, 7, 1, 7 },
};
const letter_glyphs = [26][5]u8{
    .{ 2, 5, 7, 5, 5 }, // A
    .{ 0, 0, 0, 0, 0 }, // B
    .{ 7, 4, 4, 4, 7 }, // C
    .{ 0, 0, 0, 0, 0 }, // D
    .{ 7, 4, 7, 4, 7 }, // E
    .{ 7, 4, 7, 4, 4 }, // F
    .{ 7, 4, 5, 5, 7 }, // G
    .{ 5, 5, 7, 5, 5 }, // H
    .{ 7, 2, 2, 2, 7 }, // I
    .{ 0, 0, 0, 0, 0 }, // J
    .{ 0, 0, 0, 0, 0 }, // K
    .{ 4, 4, 4, 4, 7 }, // L
    .{ 5, 7, 7, 5, 5 }, // M
    .{ 0, 0, 0, 0, 0 }, // N
    .{ 7, 5, 5, 5, 7 }, // O
    .{ 7, 5, 7, 4, 4 }, // P
    .{ 0, 0, 0, 0, 0 }, // Q
    .{ 7, 5, 7, 6, 5 }, // R
    .{ 7, 4, 7, 1, 7 }, // S
    .{ 7, 2, 2, 2, 2 }, // T
    .{ 5, 5, 5, 5, 7 }, // U
    .{ 5, 5, 5, 5, 2 }, // V
    .{ 0, 0, 0, 0, 0 }, // W
    .{ 0, 0, 0, 0, 0 }, // X
    .{ 0, 0, 0, 0, 0 }, // Y
    .{ 7, 1, 2, 4, 7 }, // Z
};

fn glyphFor(ch: u8) [5]u8 {
    if (ch >= 'A' and ch <= 'Z') return letter_glyphs[ch - 'A'];
    if (ch >= '0' and ch <= '9') return digit_glyphs[ch - '0'];
    return .{ 0, 0, 0, 0, 0 };
}

fn drawGlyph(glyph: [5]u8, x: i32, y: i32, scale: i32, color: u16) void {
    var row: i32 = 0;
    while (row < 5) : (row += 1) {
        const bits = glyph[@intCast(row)];
        var col: i32 = 0;
        while (col < 3) : (col += 1) {
            if ((bits >> @as(u3, @intCast(2 - col))) & 1 != 0)
                display.fillRect(x + col * scale, y + row * scale, scale, scale, color);
        }
    }
}

/// Draw a string. Advances 4*scale pixels per character.
pub fn draw(string: []const u8, x: i32, y: i32, scale: i32, color: u16) void {
    var cursor_x = x;
    for (string) |ch| {
        drawGlyph(glyphFor(ch), cursor_x, y, scale, color);
        cursor_x += 4 * scale;
    }
}

/// Pixel width of a string at the given scale (for centering).
pub fn measure(string: []const u8, scale: i32) i32 {
    return @as(i32, @intCast(string.len)) * 4 * scale - scale;
}

/// Draw an unsigned integer in decimal.
pub fn drawNumber(value: u32, x: i32, y: i32, scale: i32, color: u16) void {
    var digits: [10]u8 = undefined;
    var remaining = value;
    var count: usize = 0;
    if (remaining == 0) {
        digits[0] = '0';
        count = 1;
    } else {
        while (remaining > 0) : (remaining /= 10) {
            digits[count] = '0' + @as(u8, @intCast(remaining % 10));
            count += 1;
        }
    }
    var i: usize = 0;
    while (i < count) : (i += 1) {
        drawGlyph(glyphFor(digits[count - 1 - i]), x + @as(i32, @intCast(i)) * 4 * scale, y, scale, color);
    }
}

/// Draw a small "LABEL number" pair at scale 1 (used by the HUD overlay).
pub fn drawLabeled(label: []const u8, value: u32, x: i32, y: i32, color: u16) void {
    draw(label, x, y, 1, color);
    drawNumber(value, x + @as(i32, @intCast(label.len)) * 4, y, 1, color);
}
