const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const sdl_path = b.option(
        []const u8,
        "sdl",
        "Path to SDL3 directory with includes and libs")
        orelse @panic("Please set SDL3 path.");


    const root_module = b.addModule("chip8", .{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
        .link_libc = true,
        .strip = optimize != .Debug,
    });

    root_module.addIncludePath(.{
        .cwd_relative = b.pathJoin(&.{
            sdl_path,
            "include"})
    });


    root_module.addObjectFile(.{
        .cwd_relative = b.pathJoin(&.{
        sdl_path,
        "lib",
        "x64",
        "SDL3.lib"})
    });



    const exe = b.addExecutable(.{
        .name = "chip8",
        .root_module = root_module
    });

    b.installArtifact(exe);

    const sdl_dll = b.addInstallBinFile(.{
        .cwd_relative = b.pathJoin(&.{
            sdl_path,
            "lib",
            "x64",
            "SDL3.dll"})
    }, "SDL3.dll");
    b.getInstallStep().dependOn(&sdl_dll.step);


    const run_step = b.step("run", "Run chip8 emulator");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const exe_tests = b.addTest(.{
        .root_module = root_module
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);
}
