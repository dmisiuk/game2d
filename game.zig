//! SPACE SHOOTER — the game itself, built on the reusable `engine/`.
//!
//! You fly a ship around the lower screen and shoot waves of enemies and
//! asteroids falling from the top. Three enemy kinds behave differently; hitting
//! one (or being hit) spawns a colored particle burst. Run out of lives and it's
//! game over until you press SPACE.
//!
//! The engine owns all the hardware (display, keyboard, timer); this file is
//! pure game state and rules, so it would port to any framebuffer + input setup.

const display = @import("engine/display.zig");
const input = @import("engine/input.zig");
const text = @import("engine/text.zig");
const clock = @import("engine/clock.zig");

// ---- tuning ----
const max_bullets = 8;
const max_enemies = 8;
const max_rocks = 6;
const max_stars = 60;
const max_fragments = 24;
const move_speed = 2; // pixels/frame for held movement
const fire_interval = 6; // frames between shots when SPACE is held
const starting_lives = 3;

// ---- colors (RGB565) ----
const color_ship = 0x07FF; // cyan
const color_bullet = 0xFFE0; // yellow
const color_rock = 0xC618; // grey
const color_star_bright = 0xFFFF;
const color_star_dim = 0x8410;

/// The three enemy behaviours.
const EnemyKind = enum(u8) {
    drone, // dives straight down
    weaver, // zig-zags side to side
    tank, // slow and tough (3 hits)
};

fn enemyColor(kind: EnemyKind) u16 {
    return switch (kind) {
        .drone => 0xF800, // red
        .weaver => 0xF81F, // magenta
        .tank => 0xFD20, // orange
    };
}
fn enemyHitPoints(kind: EnemyKind) i32 {
    return if (kind == .tank) 3 else 1;
}
fn enemyScore(kind: EnemyKind) u32 {
    return switch (kind) {
        .drone => 10,
        .weaver => 15,
        .tank => 30,
    };
}
fn enemySprite(kind: EnemyKind) [8]u8 {
    return switch (kind) {
        .drone => sprite_drone,
        .weaver => sprite_weaver,
        .tank => sprite_tank,
    };
}

// ---- 8x8 sprites (one byte per row, bit 7 = leftmost pixel) ----
const sprite_ship = [8]u8{ 0x18, 0x3C, 0x3C, 0x7E, 0x7E, 0xFF, 0xDB, 0x81 };
const sprite_drone = [8]u8{ 0x81, 0x42, 0x7E, 0xFF, 0xFF, 0x7E, 0x3C, 0x18 };
const sprite_weaver = [8]u8{ 0x81, 0x42, 0x24, 0x18, 0x18, 0x24, 0x42, 0x81 };
const sprite_tank = [8]u8{ 0x7E, 0xFF, 0xFF, 0xDB, 0xFF, 0xFF, 0xBD, 0xC3 };
const sprite_rock = [8]u8{ 0x3C, 0x7E, 0xFF, 0xFF, 0xFF, 0xFF, 0x7E, 0x3C };

// ---- player ----
var ship_x: i32 = 0;
var ship_y: i32 = 0;
var fire_cooldown: i32 = 0;

// ---- bullets (travel up) ----
var bullet_x: [max_bullets]i32 = undefined;
var bullet_y: [max_bullets]i32 = undefined;
var bullet_active: [max_bullets]bool = undefined;

// ---- enemies ----
var enemy_x: [max_enemies]i32 = undefined;
var enemy_y: [max_enemies]i32 = undefined;
var enemy_kind: [max_enemies]EnemyKind = undefined;
var enemy_hp: [max_enemies]i32 = undefined;
var enemy_phase: [max_enemies]i32 = undefined; // drives the weaver's zig-zag
var enemy_active: [max_enemies]bool = undefined;

// ---- asteroids ----
var rock_x: [max_rocks]i32 = undefined;
var rock_y: [max_rocks]i32 = undefined;
var rock_drift: [max_rocks]i32 = undefined;
var rock_active: [max_rocks]bool = undefined;

// ---- parallax stars ----
var star_x: [max_stars]i32 = undefined;
var star_y: [max_stars]i32 = undefined;
var star_layer: [max_stars]u8 = undefined; // 0 = dim/slow, 1 = bright/fast

// ---- explosion fragments (positions are 1/16 px for smooth motion) ----
var frag_x: [max_fragments]i32 = undefined;
var frag_y: [max_fragments]i32 = undefined;
var frag_vx: [max_fragments]i32 = undefined;
var frag_vy: [max_fragments]i32 = undefined;
var frag_life: [max_fragments]i32 = undefined; // 0 = inactive
var frag_color: [max_fragments]u16 = undefined;
var frag_next: usize = 0;

// ---- run state ----
var score: u32 = 0;
var lives: u32 = starting_lives;
var game_over = false;
var restart_delay: i32 = 0; // grace frames before SPACE restarts
var game_start_tick: u64 = 0;
var enemy_spawn_timer: i32 = 0;
var rock_spawn_timer: i32 = 0;
var rng_state: u32 = 0x1234567;

fn randomU32() u32 {
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
}
fn randomColumn() i32 {
    return @intCast(randomU32() % @as(u32, @intCast(display.width - 8)));
}
fn absInt(v: i32) i32 {
    return if (v < 0) -v else v;
}
/// Axis-aligned overlap test between two ~8px sprites centered at the points.
fn overlap(ax: i32, ay: i32, bx: i32, by: i32, radius: i32) bool {
    return absInt(ax - bx) < radius and absInt(ay - by) < radius;
}

fn fireBullet() void {
    for (0..max_bullets) |i| {
        if (!bullet_active[i]) {
            bullet_x[i] = ship_x + 4;
            bullet_y[i] = ship_y;
            bullet_active[i] = true;
            return;
        }
    }
}

fn spawnEnemy() void {
    for (0..max_enemies) |i| {
        if (!enemy_active[i]) {
            const kind: EnemyKind = @enumFromInt(randomU32() % 3);
            enemy_x[i] = randomColumn();
            enemy_y[i] = -8;
            enemy_kind[i] = kind;
            enemy_hp[i] = enemyHitPoints(kind);
            enemy_phase[i] = @intCast(randomU32() % 64);
            enemy_active[i] = true;
            return;
        }
    }
}

fn spawnRock() void {
    for (0..max_rocks) |i| {
        if (!rock_active[i]) {
            rock_x[i] = randomColumn();
            rock_y[i] = -8;
            rock_drift[i] = @as(i32, @intCast(randomU32() % 3)) - 1;
            rock_active[i] = true;
            return;
        }
    }
}

/// Spawn a burst of 9 fragments at a point, in the given color.
fn explode(cx: i32, cy: i32, color: u16) void {
    for (0..9) |_| {
        const slot = frag_next;
        frag_next = (frag_next + 1) % max_fragments;
        frag_x[slot] = cx * 16;
        frag_y[slot] = cy * 16;
        frag_vx[slot] = @as(i32, @intCast(randomU32() % 96)) - 48; // ~ +/- 3 px/frame
        frag_vy[slot] = @as(i32, @intCast(randomU32() % 96)) - 48;
        frag_life[slot] = 8 + @as(i32, @intCast(randomU32() % 6));
        frag_color[slot] = color;
    }
}

fn hurtPlayer() void {
    if (lives > 0) lives -= 1;
    if (lives == 0) {
        game_over = true;
        restart_delay = 30; // ~1s so the GAME OVER screen is seen
    }
}

/// Reset all run state for a fresh game.
fn reset() void {
    score = 0;
    lives = starting_lives;
    game_over = false;
    ship_x = @divTrunc(display.width, 2) - 4;
    ship_y = display.height - 14;
    for (0..max_bullets) |i| bullet_active[i] = false;
    for (0..max_enemies) |i| enemy_active[i] = false;
    for (0..max_rocks) |i| rock_active[i] = false;
    for (0..max_fragments) |i| frag_life[i] = 0;
    enemy_spawn_timer = 0;
    rock_spawn_timer = 0;
    game_start_tick = clock.ticks();
}

/// Seconds since the current game started (for the HUD timer).
pub fn elapsedSeconds() u32 {
    return clock.secondsSince(game_start_tick);
}

/// Initialise the game (call once, after the engine is up).
pub fn init() void {
    rng_state ^= @truncate(clock.ticks());
    if (rng_state == 0) rng_state = 1;
    for (0..max_stars) |i| {
        star_x[i] = @intCast(randomU32() % @as(u32, @intCast(display.width)));
        star_y[i] = @intCast(randomU32() % @as(u32, @intCast(display.height)));
        star_layer[i] = @intCast(randomU32() % 2);
    }
    reset();
}

fn scrollStars() void {
    for (0..max_stars) |i| {
        star_y[i] += @as(i32, @intCast(star_layer[i])) + 1;
        if (star_y[i] >= display.height) {
            star_y[i] = 0;
            star_x[i] = @intCast(randomU32() % @as(u32, @intCast(display.width)));
        }
    }
}

/// Advance one frame of game logic.
pub fn update() void {
    // Serial fallback: apply one-shot key actions as nudges.
    while (input.nextSerialAction()) |action| {
        switch (action) {
            .up => ship_y -= 4,
            .down => ship_y += 4,
            .left => ship_x -= 4,
            .right => ship_x += 4,
            .fire => if (!game_over) fireBullet(),
            .toggle => {}, // handled by main via input.toggle_overlay
        }
    }

    scrollStars();

    if (game_over) {
        if (restart_delay > 0) restart_delay -= 1;
        if (input.fire and restart_delay <= 0) reset();
        return;
    }

    // Held-key movement (in-window keyboard).
    if (input.left) ship_x -= move_speed;
    if (input.right) ship_x += move_speed;
    if (input.up) ship_y -= move_speed;
    if (input.down) ship_y += move_speed;
    ship_x = clampInt(ship_x, 0, display.width - 8);
    ship_y = clampInt(ship_y, 0, display.height - 8);

    // Auto-fire while SPACE is held.
    if (input.fire and fire_cooldown == 0) {
        fireBullet();
        fire_cooldown = fire_interval;
    }
    if (fire_cooldown > 0) fire_cooldown -= 1;

    // Spawning (enemies speed up a little as the game goes on).
    enemy_spawn_timer -= 1;
    if (enemy_spawn_timer <= 0) {
        spawnEnemy();
        enemy_spawn_timer = 34 - @as(i32, @intCast(@min(elapsedSeconds(), 20)));
    }
    rock_spawn_timer -= 1;
    if (rock_spawn_timer <= 0) {
        spawnRock();
        rock_spawn_timer = 70;
    }

    moveBullets();
    moveEnemies();
    moveRocks();
    moveFragments();
    resolveCollisions();
}

fn clampInt(v: i32, lo: i32, hi: i32) i32 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn moveBullets() void {
    for (0..max_bullets) |i| {
        if (!bullet_active[i]) continue;
        bullet_y[i] -= 4;
        if (bullet_y[i] < -4) bullet_active[i] = false;
    }
}

fn moveEnemies() void {
    for (0..max_enemies) |i| {
        if (!enemy_active[i]) continue;
        enemy_phase[i] += 1;
        switch (enemy_kind[i]) {
            .drone => enemy_y[i] += 2,
            .weaver => {
                enemy_y[i] += 1;
                enemy_x[i] += if ((@divTrunc(enemy_phase[i], 8) & 1) == 0) @as(i32, 2) else -2;
            },
            .tank => enemy_y[i] += 1,
        }
        if (enemy_y[i] > display.height or enemy_x[i] < -8 or enemy_x[i] > display.width)
            enemy_active[i] = false;
    }
}

fn moveRocks() void {
    for (0..max_rocks) |i| {
        if (!rock_active[i]) continue;
        rock_y[i] += 1;
        rock_x[i] += rock_drift[i];
        if (rock_y[i] > display.height) rock_active[i] = false;
    }
}

fn moveFragments() void {
    for (0..max_fragments) |i| {
        if (frag_life[i] <= 0) continue;
        frag_x[i] += frag_vx[i];
        frag_y[i] += frag_vy[i];
        frag_life[i] -= 1;
    }
}

fn resolveCollisions() void {
    // Bullets vs enemies and asteroids.
    for (0..max_bullets) |b| {
        if (!bullet_active[b]) continue;
        for (0..max_enemies) |e| {
            if (!enemy_active[e]) continue;
            const radius: i32 = if (enemy_kind[e] == .tank) 11 else 6;
            if (overlap(bullet_x[b], bullet_y[b], enemy_x[e] + 4, enemy_y[e] + 4, radius)) {
                enemy_hp[e] -= 1;
                bullet_active[b] = false;
                if (enemy_hp[e] <= 0) {
                    enemy_active[e] = false;
                    score += enemyScore(enemy_kind[e]);
                    explode(enemy_x[e] + 4, enemy_y[e] + 4, enemyColor(enemy_kind[e]));
                }
                break;
            }
        }
        if (!bullet_active[b]) continue;
        for (0..max_rocks) |r| {
            if (!rock_active[r]) continue;
            if (overlap(bullet_x[b], bullet_y[b], rock_x[r] + 4, rock_y[r] + 4, 6)) {
                rock_active[r] = false;
                bullet_active[b] = false;
                score += 5;
                explode(rock_x[r] + 4, rock_y[r] + 4, color_rock);
                break;
            }
        }
    }

    // Player vs enemies and asteroids.
    for (0..max_enemies) |e| {
        if (!enemy_active[e]) continue;
        if (overlap(ship_x + 4, ship_y + 4, enemy_x[e] + 4, enemy_y[e] + 4, 7)) {
            enemy_active[e] = false;
            explode(enemy_x[e] + 4, enemy_y[e] + 4, enemyColor(enemy_kind[e]));
            hurtPlayer();
        }
    }
    for (0..max_rocks) |r| {
        if (!rock_active[r]) continue;
        if (overlap(ship_x + 4, ship_y + 4, rock_x[r] + 4, rock_y[r] + 4, 7)) {
            rock_active[r] = false;
            explode(rock_x[r] + 4, rock_y[r] + 4, color_rock);
            hurtPlayer();
        }
    }
}

fn drawStars() void {
    for (0..max_stars) |i| {
        display.pixel(star_x[i], star_y[i], if (star_layer[i] == 1) color_star_bright else color_star_dim);
    }
}

fn drawFragments() void {
    for (0..max_fragments) |i| {
        if (frag_life[i] > 0) {
            const size: i32 = if (frag_life[i] > 9) 3 else if (frag_life[i] > 5) 2 else 1;
            display.fillRect(frag_x[i] >> 4, frag_y[i] >> 4, size, size, frag_color[i]);
        }
    }
}

/// Render the current frame (overlay is drawn separately by main).
pub fn render() void {
    display.clear();
    drawStars();

    if (game_over) {
        const title = "GAME OVER";
        text.draw(title, @divTrunc(display.width - text.measure(title, 2), 2), @divTrunc(display.height, 2) - 20, 2, 0xF800);
        text.drawNumber(score, @divTrunc(display.width, 2) - 6, @divTrunc(display.height, 2), 2, 0xFFE0);
        const prompt = "SPACE";
        text.draw(prompt, @divTrunc(display.width - text.measure(prompt, 1), 2), @divTrunc(display.height, 2) + 18, 1, 0xFFFF);
        return;
    }

    for (0..max_rocks) |i| {
        if (rock_active[i]) display.blitSprite(sprite_rock, rock_x[i], rock_y[i], 1, color_rock);
    }
    for (0..max_enemies) |i| {
        if (enemy_active[i]) display.blitSprite(enemySprite(enemy_kind[i]), enemy_x[i], enemy_y[i], 1, enemyColor(enemy_kind[i]));
    }
    for (0..max_bullets) |i| {
        if (bullet_active[i]) display.fillRect(bullet_x[i], bullet_y[i] - 2, 1, 4, color_bullet);
    }
    drawFragments();
    display.blitSprite(sprite_ship, ship_x, ship_y, 1, color_ship);

    // HUD: score (top-left), lives as ship icons (top-right).
    text.drawNumber(score, 4, 4, 2, 0xFFE0);
    var l: u32 = 0;
    while (l < lives) : (l += 1)
        display.blitSprite(sprite_ship, display.width - 9 - @as(i32, @intCast(l)) * 9, 4, 1, color_ship);
}
