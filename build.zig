// SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The library module, importable by consumers as @import("kitty").
    const mod = b.addModule("kitty", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = mod });
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(tests).step);

    // The program tests/terminal.py runs inside a real terminal.
    const scenes = b.addExecutable(.{ .name = "scenes", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/scenes.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "kitty", .module = mod }},
    }) });
    b.step("scenes", "Build the real-terminal scenes").dependOn(&b.addInstallArtifact(scenes, .{}).step);
}
