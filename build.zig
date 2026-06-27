const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .riscv64,
        .os_tag = .freestanding,
        .abi = .none,
    });

    // Square render resolution. `zig build -Dres=96`. Cost & RAM scale ~res^2.
    // Pure 2D (no z-buffer, no small3dlib) so this is much lighter than game3d.
    const res = b.option(u32, "res", "square render resolution in px (default 128)") orelse 128;

    const mod = b.createModule(.{
        .root_source_file = b.path("main.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
        .code_model = .medium,
    });

    const options = b.addOptions();
    options.addOption(u32, "res", res);
    mod.addImport("config", options.createModule());

    const exe = b.addExecutable(.{ .name = "kernel.elf", .root_module = mod });
    exe.setLinkerScript(b.path("linker.ld"));
    b.installArtifact(exe);
}
