# Space Shooter 2D — a tiny bare-metal Zig game + reusable engine

[![CI](https://github.com/dmisiuk/game2d/actions/workflows/ci.yml/badge.svg)](https://github.com/dmisiuk/game2d/actions/workflows/ci.yml)

A 2D vertical space shooter that runs on **bare metal** (no OS, no libc) on a
RISC-V target under QEMU, rendering to a framebuffer (`ramfb`) and reading an
in-window keyboard (`virtio-keyboard`). It's written in Zig and split into a
small, reusable **engine** plus the **game** on top.

It's also a teaching piece for "how cheap can a game be": it draws a live
overlay of **FPS / MHZ / RAM / TIME**, and the whole thing fits in tens of KB of
RAM with no GPU, no z-buffer, and no 3D math — just sprite blits to a
framebuffer.

## Demo

![Space Shooter 2D gameplay](docs/demo.gif)

The live overlay (`FPS / MHZ / RAM / TIME`) is the running game profiling itself
inside the QEMU window. ▶ [Watch the full-quality clip (MP4)](docs/demo.mp4).

## Run it

### Prerequisites

You need two tools on your `PATH`:

- **Zig 0.16.0** — <https://ziglang.org/download/>
- **QEMU** with the RISC-V system emulator (`qemu-system-riscv64`)
  - macOS: `brew install qemu`
  - Debian/Ubuntu: `sudo apt install qemu-system-misc`

Then clone and run:

```sh
git clone https://github.com/dmisiuk/game2d.git
cd game2d
./run.sh                  # graphical window, 128×128, 30 FPS
./run-mcu.sh 6 96         # simulate a ~16 MHz CPU at 96×96  → locked 30 FPS
./run-mcu.sh 10 96        # simulate a ~1 MHz CPU            → slow-motion
```

`run.sh` runs `zig build` then launches QEMU. The resolution is a build option:
`zig build -Dres=96` (square; cost and RAM scale with res²). To just build
without running, use `zig build` — the kernel lands at `zig-out/bin/kernel.elf`.

**Controls:** `W A S D` or arrow keys = move, `SPACE` = shoot (hold to
auto-fire), `P` = toggle the overlay. Out of lives → **GAME OVER**, `SPACE` to
restart. **Click the window first** so it has keyboard focus.

> QEMU must be told to use the modern virtio transport
> (`-global virtio-mmio.force-legacy=false`) or no key ever reaches the game.
> Both run scripts already do this.

## Project layout

```
main.zig          boot (_start) + the fixed-rate game loop that wires it together
game.zig          the game: entities, rules, rendering (no hardware here)
engine/
  uart.zig        16550 serial — debug output + fallback keyboard
  display.zig     ramfb setup + RGB565 framebuffer + draw primitives
  input.zig       virtio-keyboard (held-key state) + serial key decoding
  text.zig        3×5 bitmap font, text/number drawing
  clock.zig       CLINT timer + 30 FPS frame pacing (WFI)
  profiler.zig    on-screen FPS / MHZ / RAM / TIME overlay
build.zig         build config + the -Dres resolution option
linker.ld         memory layout (code at 0x80000000, 16 KiB stack)
```

The split line is **engine = reusable across games, game = this game**. Nothing
in `engine/` knows about ships or asteroids; nothing in `game.zig` touches a
hardware register.

## The game loop (`main.zig`)

```zig
while (true) {
    const sample = profiler.beginFrameSample();
    input.poll();                       // read the keyboard
    ... toggle overlay on P ...
    game.update();                      // advance one frame of logic
    game.render();                      // draw into the back buffer
    profiler.draw(game.elapsedSeconds());
    profiler.endFrameSample(sample);    // measure work (excludes the blit)
    display.present();                  // blit RGB565 → the ramfb window
    clock.waitNextFrame();              // sleep until the next 30 FPS tick
}
```

## Reusing the engine for a different game

Write a new `game.zig` exposing `init()`, `update()`, `render()`,
`elapsedSeconds()`, and keep `main.zig` as-is. From your game you have:

- **Drawing** — `display.clear()`, `display.pixel(x,y,c)`,
  `display.fillRect(x,y,w,h,c)`, `display.blitSprite(rows, x,y, scale, c)`,
  and `display.width` / `display.height`. Colors are RGB565 (`display.rgb(r,g,b)`).
- **Input** — held booleans `input.up/down/left/right/fire`, the edge flag
  `input.toggle_overlay`, and `input.nextSerialAction()` for the serial path.
- **Text** — `text.draw`, `text.drawNumber`, `text.measure` (for centering).
- **Time** — `clock.ticks()`, `clock.secondsSince(t)`; pacing is automatic.

## Notes on the timing and the overlay numbers

- **Frame pacing uses `wfi` (wait-for-interrupt), not a busy-wait.** A busy-wait
  paces *virtual* time, which under QEMU `-icount` races ahead of the wall clock
  and makes the game run too fast on a simulated slow CPU. `wfi` makes the core
  genuinely idle, so QEMU paces it to real time — correct speed on both real and
  throttled runs (and it's how you'd save power on real hardware).
- **The overlay's MHZ is a relative gauge, not a hardware spec.** It's derived
  from QEMU's retired-instruction counter, which over-counts framebuffer stores
  and assumes 1 instruction/cycle, so it reads *high* versus real silicon. It is
  consistent with QEMU's own `-icount`, so it predicts behavior under
  `run-mcu.sh` well; a real MCU's framebuffer clear is much cheaper.
- **RAM** shown is a real-hardware estimate: the RGB565 framebuffer + ~16 KiB
  stack, excluding the QEMU-only XRGB front buffer (real hardware blits RGB565
  straight to the panel via the display's own memory).

## Why no off-the-shelf 2D engine?

At this class of hardware (~MHz CPU, ~KB RAM) there isn't one worth using:
raylib / SDL / mach / zig-gamedev need an OS and a GPU; LVGL / microui are UI
toolkits, not game engines; PICO-8 / TIC-80 are fantasy consoles, not embeddable
libraries. The standard practice is exactly this — a small game loop against a
framebuffer — which is what the `engine/` here is.
