// SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
//! Writes one scene for a real terminal to standard output, built with the
//! library; tests/terminal.py runs the scenes and checks the replies. The
//! pictures are left on screen to be looked at.
//!
//!     scenes NAME DIRECTORY
//!     scenes check FILE
//!
//! `check` prints what `detect.check` makes of the replies saved in FILE.

const std = @import("std");
const kitty = @import("kitty");

const Io = std.Io;
const graphics = kitty.graphics;
const animation = kitty.animation;

const side = 64;
const Pixels = [side * side * 4]u8;

fn solid(r: u8, g: u8, b: u8) Pixels {
    var p: Pixels = undefined;
    var i: usize = 0;
    while (i < p.len) : (i += 4) p[i..][0..4].* = .{ r, g, b, 255 };
    return p;
}

fn goto(w: *Io.Writer, row: u32, column: u32) !void {
    try w.print("\x1b[{d};{d}H", .{ row, column });
}

fn label(w: *Io.Writer, row: u32, column: u32, text: []const u8) !void {
    try goto(w, row, column);
    try w.writeAll(text);
}

/// Transmit a solid square without showing it.
fn store(w: *Io.Writer, id: u32, r: u8, g: u8, b: u8) !void {
    const p = solid(r, g, b);
    try graphics.writeImage(w, &p, .{ .format = .rgba, .width = side, .height = side, .id = id, .action = .transmit });
}

const box: graphics.Placement = .{ .columns = 6, .rows = 3 };

fn media(w: *Io.Writer, io: Io, gpa: std.mem.Allocator, dir: []const u8) !void {
    var buf: [512]u8 = undefined;
    const common: graphics.Transmit = .{ .format = .png, .columns = 6, .rows = 3, .quiet = false, .keep_cursor = true };

    var t = common;
    try label(w, 1, 1, "file");
    try goto(w, 2, 1);
    t.id = 101;
    t.medium = .file;
    try graphics.writeImage(w, try std.fmt.bufPrint(&buf, "{s}/square.png", .{dir}), t);

    try label(w, 1, 10, "temp file");
    try goto(w, 2, 10);
    t.id = 102;
    t.medium = .temporary_file;
    try graphics.writeImage(w, try std.fmt.bufPrint(&buf, "{s}/tty-graphics-protocol.png", .{dir}), t);

    try label(w, 1, 21, "S and O");
    try goto(w, 2, 21);
    try graphics.writeImage(w, try std.fmt.bufPrint(&buf, "{s}/offset.rgb", .{dir}), .{
        .format = .rgb,
        .width = side,
        .height = side,
        .medium = .file,
        .size = side * side * 3,
        .offset = 4096,
        .id = 103,
        .columns = 6,
        .rows = 3,
        .quiet = false,
        .keep_cursor = true,
    });

    try label(w, 1, 30, "shm");
    try goto(w, 2, 30);
    t = common;
    t.id = 104;
    t.medium = .shared_memory;
    try graphics.writeImage(w, "/kitty-zig-test", t);

    try label(w, 1, 39, "png+zlib");
    try goto(w, 2, 39);
    const z = try Io.Dir.cwd().readFileAlloc(io, try std.fmt.bufPrint(&buf, "{s}/square.png.z", .{dir}), gpa, .limited(1 << 20));
    t = common;
    t.id = 105;
    t.zlib = true;
    // The size of the PNG itself, not of the compressed stream.
    const raw = try Io.Dir.cwd().readFileAlloc(io, try std.fmt.bufPrint(&buf, "{s}/square.png.raw", .{dir}), gpa, .limited(1 << 20));
    t.size = @intCast(raw.len);
    try graphics.writeImage(w, z, t);

    try label(w, 6, 1, "number");
    try goto(w, 7, 1);
    const p = solid(255, 128, 0);
    try graphics.writeImage(w, &p, .{ .format = .rgba, .width = side, .height = side, .number = 13, .action = .transmit, .quiet = false });
    var by_number = box;
    by_number.quiet = false;
    try graphics.writePlaceImage(w, .{ .number = 13 }, by_number, .none);

    try label(w, 6, 12, "X,Y offset");
    try store(w, 106, 0, 200, 200);
    try goto(w, 7, 12);
    try graphics.writePlace(w, 106, .{ .columns = 6, .rows = 3, .cell_x = 5, .cell_y = 9, .quiet = false }, .none);

    // The parent is red; the child must appear 9 columns to its right.
    try label(w, 11, 1, "relative: red parent, green child to its right");
    try store(w, 107, 200, 0, 0);
    try store(w, 108, 0, 200, 0);
    try goto(w, 12, 1);
    try graphics.writePlace(w, 107, .{ .placement_id = 1, .columns = 6, .rows = 3, .quiet = false }, .none);
    try graphics.writePlace(w, 108, .{ .placement_id = 1, .columns = 6, .rows = 3, .quiet = false, .relative = .{ .image_id = 107, .placement_id = 1, .columns = 9 } }, .none);
    try graphics.writePlace(w, 108, .{ .placement_id = 2, .quiet = false, .relative = .{ .image_id = 107, .placement_id = 99 } }, .none);

    try label(w, 16, 1, "placeholders: id 42, large id, placement id");
    const ids = [_]u32{ 42, 43 + (2 << 24), 0x010203 };
    const colours = [_][3]u8{ .{ 255, 0, 255 }, .{ 255, 255, 0 }, .{ 0, 128, 255 } };
    for (ids, colours, 0..) |id, c, n| {
        try store(w, id, c[0], c[1], c[2]);
        const placement: ?u32 = if (n == 2) 5 else null;
        try graphics.writePlace(w, id, .{ .virtual = true, .columns = 6, .rows = 3, .placement_id = placement }, .none);
        var row: u32 = 0;
        while (row < 3) : (row += 1) {
            try goto(w, 17 + row, 1 + @as(u32, @intCast(n)) * 9);
            try kitty.placeholder.writeRow(w, .{ .image_id = id, .columns = 6, .placement_id = placement }, row);
        }
    }
}

fn frames(w: *Io.Writer) !void {
    const green = solid(0, 200, 0);
    const blue = solid(0, 0, 255);
    const quarter: graphics.Placement = .{ .columns = 8, .rows = 4 };

    try label(w, 1, 1, "frame 2: green");
    try store(w, 201, 200, 0, 0);
    try animation.writeFrame(w, .{ .id = 201 }, &green, .{ .format = .rgba, .width = side, .height = side, .report_errors = true, .quiet = false });
    try animation.writeControl(w, .{ .id = 201 }, .{ .current = 2 }, .none);
    try goto(w, 2, 1);
    try graphics.writePlace(w, 201, quarter, .none);

    try label(w, 1, 20, "red, blue top left");
    try store(w, 202, 200, 0, 0);
    try animation.writeFrame(w, .{ .id = 202 }, blue[0 .. 32 * 32 * 4], .{ .format = .rgba, .width = 32, .height = 32, .base = 1, .quiet = false });
    try animation.writeControl(w, .{ .id = 202 }, .{ .current = 2 }, .none);
    try goto(w, 2, 20);
    try graphics.writePlace(w, 202, quarter, .none);

    // Frame 2 is green with a white square in its top left corner; the square
    // is composed onto the bottom right of the red frame 1.
    try label(w, 1, 40, "red, white bottom right");
    try store(w, 203, 200, 0, 0);
    var source = solid(0, 200, 0);
    for (0..16) |y| {
        for (0..16) |x| source[(y * side + x) * 4 ..][0..4].* = @splat(255);
    }
    try animation.writeFrame(w, .{ .id = 203 }, &source, .{ .format = .rgba, .width = side, .height = side, .quiet = false });
    try animation.writeCompose(w, .{ .id = 203 }, .{ .source = 2, .destination = 1, .width = 16, .height = 16, .x = 48, .y = 48, .quiet = false }, .none);
    try goto(w, 2, 40);
    try graphics.writePlace(w, 203, quarter, .none);

    try label(w, 7, 1, "running: red/green");
    try store(w, 204, 200, 0, 0);
    try animation.writeFrame(w, .{ .id = 204 }, &green, .{ .format = .rgba, .width = side, .height = side, .gap = 500 });
    try animation.writeControl(w, .{ .id = 204 }, .{ .frame = 1, .gap = 500 }, .none);
    try animation.writeControl(w, .{ .id = 204 }, .{ .state = .run, .loops = 1 }, .none);
    try goto(w, 8, 1);
    try graphics.writePlace(w, 204, quarter, .none);
}

/// Seven squares, each removed by a different delete form except the last.
fn delete(w: *Io.Writer) !void {
    try label(w, 1, 1, "only the white square (column 55) stays");
    for (0..7) |n| {
        const id: u32 = 301 + @as(u32, @intCast(n));
        const white = n == 6;
        try store(w, id, 255, if (white) 255 else 60, if (white) 255 else 60);
        try goto(w, 3, 1 + @as(u32, @intCast(n)) * 9);
        var p = box;
        if (n == 2) p.z = 7;
        try graphics.writePlace(w, id, p, .none);
    }
    try graphics.writeDelete(w, .{ .cell = .{ .x = 2, .y = 4 } }, false, false, .none);
    try graphics.writeDelete(w, .{ .column = 12 }, false, false, .none);
    try graphics.writeDelete(w, .{ .z = 7 }, false, false, .none);
    try graphics.writeDelete(w, .{ .cell_z = .{ .x = 29, .y = 4, .z = 0 } }, false, false, .none);
    try goto(w, 4, 38);
    try graphics.writeDelete(w, .at_cursor, false, false, .none);
    try graphics.writeDelete(w, .{ .id_range = .{ .first = 306, .last = 306 } }, false, false, .none);

    // Lowercase keeps the data, so the image can be placed again; uppercase
    // does not.
    var again: graphics.Placement = .{ .quiet = false, .columns = 2, .rows = 1 };
    again.placement_id = 9;
    try goto(w, 8, 1);
    try graphics.writePlace(w, 301, again, .none);
    try graphics.writeDelete(w, .{ .image = .{ .id = 301 } }, true, false, .none);
    try graphics.writePlace(w, 301, again, .none);

    try store(w, 310, 0, 255, 0);
    try goto(w, 8, 10);
    try graphics.writePlace(w, 310, box, .none);
    try graphics.writeDelete(w, .{ .row = 9 }, true, false, .none);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) return error.Usage;

    var buf: [4096]u8 = undefined;
    var file = Io.File.stdout().writer(init.io, &buf);
    const w = &file.interface;
    if (std.mem.eql(u8, args[1], "media")) {
        try media(w, init.io, arena, args[2]);
    } else if (std.mem.eql(u8, args[1], "frames")) {
        try frames(w);
    } else if (std.mem.eql(u8, args[1], "delete")) {
        try delete(w);
    } else if (std.mem.eql(u8, args[1], "detect")) {
        try w.writeAll(kitty.detect.request);
    } else if (std.mem.eql(u8, args[1], "check")) {
        const replies = try Io.Dir.cwd().readFileAlloc(init.io, args[2], arena, .limited(1 << 16));
        try w.print("{t}\n", .{kitty.detect.check(replies)});
    } else return error.Usage;
    try w.flush();
}
