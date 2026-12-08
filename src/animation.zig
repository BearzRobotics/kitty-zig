// SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
//! Animation: adding frames to an image, controlling playback and composing one
//! frame onto another. Frames are numbered from 1; frame 1 is the image itself.
//!
//! Upstream: "Animation", https://sw.kovidgoyal.net/kitty/graphics-protocol/
//! (Kitty 0.20; composition 0.22).

const std = @import("std");
const esc = @import("escape.zig");
const graphics = @import("graphics.zig");
const passthrough = @import("passthrough.zig");

const Io = std.Io;
const Image = graphics.Image;

pub const Frame = struct {
    format: graphics.Format,
    /// Size of the pixel rectangle sent, required for `rgb` and `rgba`, and
    /// where it goes in the frame. It may be smaller than the image.
    width: u32 = 0,
    height: u32 = 0,
    x: u32 = 0,
    y: u32 = 0,
    /// Start from a copy of this frame (`c=`). Null: from `background`.
    base: ?u32 = null,
    /// Change this existing frame instead of adding one (`r=`).
    edit: ?u32 = null,
    /// Milliseconds before the next frame (`z=`). Negative: never shown, only
    /// a base for others. Null: the terminal's default, 40.
    gap: ?i32 = null,
    /// Overwrite pixels instead of alpha blending (`X=1`).
    replace: bool = false,
    /// RGBA colour (0xRRGGBBAA) of the pixels no data covers (`Y=`).
    background: ?u32 = null,
    medium: graphics.Medium = .direct,
    zlib: bool = false,
    size: ?u32 = null,
    offset: ?u32 = null,
    quiet: bool = true,
    report_errors: bool = false,
    passthrough: passthrough.Mode = .none,
};

/// Send frame data for `image` (`a=f`), in chunks.
pub fn writeFrame(w: *Io.Writer, image: Image, data: []const u8, f: Frame) graphics.WriteError!void {
    try graphics.checkData(data, .{ .format = f.format, .width = f.width, .height = f.height, .medium = f.medium, .zlib = f.zlib, .size = f.size });

    var keys: [graphics.max_keys]u8 = undefined;
    var k = Io.Writer.fixed(&keys);
    k.print("a=f,f={d}", .{@backingInt(f.format)}) catch unreachable;
    image.writeKey(&k) catch unreachable;
    if (f.format != .png) k.print(",s={d},v={d}", .{ f.width, f.height }) catch unreachable;
    graphics.writeSourceKeys(&k, f.medium, f.zlib, f.size, f.offset) catch unreachable;
    if (f.x != 0) k.print(",x={d}", .{f.x}) catch unreachable;
    if (f.y != 0) k.print(",y={d}", .{f.y}) catch unreachable;
    if (f.base) |v| k.print(",c={d}", .{v}) catch unreachable;
    if (f.edit) |v| k.print(",r={d}", .{v}) catch unreachable;
    if (f.gap) |v| k.print(",z={d}", .{v}) catch unreachable;
    if (f.replace) k.writeAll(",X=1") catch unreachable;
    if (f.background) |v| k.print(",Y={d}", .{v}) catch unreachable;

    try graphics.writeChunks(w, data, .{
        .first = k.buffered(),
        .later = "a=f,",
        .quiet = graphics.quietKey(f.quiet, f.report_errors),
        .passthrough = f.passthrough,
    });
}

pub const State = enum(u8) {
    stop = 1,
    /// Run, and at the last frame wait for more instead of looping.
    run_loading = 2,
    run = 3,
};

pub const Control = struct {
    state: ?State = null,
    /// Show this frame now (`c=`).
    current: ?u32 = null,
    /// Set the gap of frame `frame` (`r=`, `z=`). Frame 1 starts with none, so
    /// an animation that includes it must set one.
    frame: ?u32 = null,
    gap: ?i32 = null,
    /// `v=`: 1 loops for ever; n above 1 loops n - 1 times.
    loops: ?u32 = null,
    quiet: bool = true,
};

/// Start, stop or adjust the animation of `image` (`a=a`).
pub fn writeControl(w: *Io.Writer, image: Image, c: Control, mode: passthrough.Mode) Io.Writer.Error!void {
    var buf: [128]u8 = undefined;
    var sw = Io.Writer.fixed(&buf);
    sw.writeAll(esc.APC ++ "Ga=a") catch unreachable;
    image.writeKey(&sw) catch unreachable;
    if (c.state) |v| sw.print(",s={d}", .{@backingInt(v)}) catch unreachable;
    if (c.current) |v| sw.print(",c={d}", .{v}) catch unreachable;
    if (c.frame) |v| sw.print(",r={d}", .{v}) catch unreachable;
    if (c.gap) |v| sw.print(",z={d}", .{v}) catch unreachable;
    if (c.loops) |v| sw.print(",v={d}", .{v}) catch unreachable;
    if (c.quiet) sw.writeAll(",q=2") catch unreachable;
    sw.writeAll(esc.ST) catch unreachable;
    try passthrough.write(w, mode, sw.buffered());
}

pub const Compose = struct {
    /// The frame copied from (`r=`) and the frame changed (`c=`).
    source: u32,
    destination: u32,
    /// Size of the rectangle. Null: the whole image.
    width: ?u32 = null,
    height: ?u32 = null,
    /// Top left corner of the rectangle in the source (`X=`, `Y=`) and in the
    /// destination (`x=`, `y=`).
    source_x: u32 = 0,
    source_y: u32 = 0,
    x: u32 = 0,
    y: u32 = 0,
    /// Overwrite pixels instead of alpha blending (`C=1`).
    replace: bool = false,
    quiet: bool = true,
};

/// Compose a rectangle of one frame of `image` onto another (`a=c`).
///
/// The protocol document disagrees with itself about these keys (its prose
/// against its key table). This follows its example, which is what Kitty 0.45
/// does (tests/scenes.zig).
pub fn writeCompose(w: *Io.Writer, image: Image, c: Compose, mode: passthrough.Mode) Io.Writer.Error!void {
    var buf: [192]u8 = undefined;
    var sw = Io.Writer.fixed(&buf);
    sw.writeAll(esc.APC ++ "Ga=c") catch unreachable;
    image.writeKey(&sw) catch unreachable;
    sw.print(",r={d},c={d}", .{ c.source, c.destination }) catch unreachable;
    if (c.width) |v| sw.print(",w={d}", .{v}) catch unreachable;
    if (c.height) |v| sw.print(",h={d}", .{v}) catch unreachable;
    if (c.source_x != 0) sw.print(",X={d}", .{c.source_x}) catch unreachable;
    if (c.source_y != 0) sw.print(",Y={d}", .{c.source_y}) catch unreachable;
    if (c.x != 0) sw.print(",x={d}", .{c.x}) catch unreachable;
    if (c.y != 0) sw.print(",y={d}", .{c.y}) catch unreachable;
    if (c.replace) sw.writeAll(",C=1") catch unreachable;
    if (c.quiet) sw.writeAll(",q=2") catch unreachable;
    sw.writeAll(esc.ST) catch unreachable;
    try passthrough.write(w, mode, sw.buffered());
}

test "frames repeat a=f on every chunk" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeFrame(&aw.writer, .{ .id = 3 }, "abc", .{ .format = .rgb, .width = 1, .height = 1, .x = 10, .y = 5, .base = 1, .gap = -1, .replace = true, .background = 0xff0000ff });
    try t.expectEqualStrings("\x1b_Ga=f,f=24,i=3,s=1,v=1,x=10,y=5,c=1,z=-1,X=1,Y=4278190335,q=2,m=0;YWJj\x1b\\", aw.written());
    aw.clearRetainingCapacity();
    const data: [4000]u8 = @splat(0);
    try writeFrame(&aw.writer, .{ .number = 4 }, &data, .{ .format = .png, .edit = 2 });
    try t.expect(std.mem.startsWith(u8, aw.written(), "\x1b_Ga=f,f=100,I=4,r=2,q=2,m=1;"));
    try t.expect(std.mem.indexOf(u8, aw.written(), "\x1b_Ga=f,m=0,q=2;") != null);
}

test "control and compose" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeControl(&aw.writer, .{ .id = 7 }, .{ .frame = 3, .gap = 48, .quiet = false }, .none);
    try writeControl(&aw.writer, .{ .id = 3 }, .{ .state = .run, .current = 7, .loops = 1 }, .none);
    // The document's composition example.
    try writeCompose(&aw.writer, .{ .id = 1 }, .{ .source = 7, .destination = 9, .width = 23, .height = 27, .source_x = 4, .source_y = 8, .x = 1, .y = 3, .quiet = false }, .none);
    try t.expectEqualStrings("\x1b_Ga=a,i=7,r=3,z=48\x1b\\\x1b_Ga=a,i=3,s=3,c=7,v=1,q=2\x1b\\\x1b_Ga=c,i=1,r=7,c=9,w=23,h=27,X=4,Y=8,x=1,y=3\x1b\\", aw.written());
}
