// SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
//! Kitty graphics protocol: support query, transmission, placement, deletion
//! and replies. Nothing here does I/O on a terminal: commands are written to an
//! `Io.Writer`, and replies are parsed from bytes the caller has read.
//!
//! The query transmits a 1x1 RGB pixel with action `q`, which asks the
//! terminal to decode it and answer without displaying anything. A reply of
//! `OK` therefore shows that the terminal can parse and decode a graphics
//! command, which is stronger than merely advertising the protocol.

const std = @import("std");
const esc = @import("escape.zig");
const reply = @import("reply.zig");
const passthrough = @import("passthrough.zig");

/// Image id used by the probe; the reply echoes it so it can be matched.
pub const query_id: u32 = 31;

/// `ESC _ G i=31,s=1,v=1,a=q,t=d,f=24;AAAA ESC \`
/// (`AAAA` is base64 for three zero bytes: one black RGB pixel).
pub const query_request = esc.APC ++ "Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA" ++ esc.ST;

pub const QueryResult = enum { ok, failed };

/// Any reply to a graphics command: `ESC _ G i=ID[,I=NUMBER][,p=PLACEMENT] ; MESSAGE ESC \\`.
/// The message is `OK` or an error such as `ENOENT:...`.
pub const Reply = struct {
    id: ?u32,
    placement: ?u32,
    /// The image number the command used; `id` is then the id the terminal chose.
    number: ?u32 = null,
    ok: bool,
    /// Text after the `;`, borrowed from the input.
    message: []const u8,
};

/// Parse the APC body of a graphics reply; null if it is not one.
pub fn parseReply(apc_body: []const u8) ?Reply {
    if (apc_body.len == 0 or apc_body[0] != 'G') return null;
    const semi = std.mem.indexOfScalar(u8, apc_body, ';') orelse return null;
    var r: Reply = .{ .id = null, .placement = null, .ok = false, .message = apc_body[semi + 1 ..] };
    var it = std.mem.splitScalar(u8, apc_body[1..semi], ',');
    while (it.next()) |kv| {
        if (std.mem.startsWith(u8, kv, "i=")) r.id = std.fmt.parseInt(u32, kv[2..], 10) catch return null;
        if (std.mem.startsWith(u8, kv, "I=")) r.number = std.fmt.parseInt(u32, kv[2..], 10) catch return null;
        if (std.mem.startsWith(u8, kv, "p=")) r.placement = std.fmt.parseInt(u32, kv[2..], 10) catch return null;
    }
    r.ok = std.mem.eql(u8, r.message, "OK");
    return r;
}

/// Interpret an APC body such as `Gi=31;OK`. Returns null when the body is
/// not a graphics reply to our query.
pub fn parseQueryReply(apc_body: []const u8) ?QueryResult {
    return parseQueryReplyFor(apc_body, query_id);
}

/// As `parseQueryReply`, for a query sent with image id `want`.
pub fn parseQueryReplyFor(apc_body: []const u8, want: u32) ?QueryResult {
    if (apc_body.len == 0 or apc_body[0] != 'G') return null;
    const semi = std.mem.indexOfScalar(u8, apc_body, ';') orelse return null;
    const control = apc_body[1..semi];
    const message = apc_body[semi + 1 ..];

    var id_ok = false;
    var it = std.mem.splitScalar(u8, control, ',');
    while (it.next()) |kv| {
        if (std.mem.startsWith(u8, kv, "i=")) {
            const id = std.fmt.parseInt(u32, kv[2..], 10) catch return null;
            id_ok = id == want;
        }
    }
    if (!id_ok) return null;
    return if (std.mem.eql(u8, message, "OK")) .ok else .failed;
}

test "query request bytes" {
    try std.testing.expectEqualStrings("\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\", query_request);
}

test "query replies" {
    const t = std.testing;
    try t.expectEqual(QueryResult.ok, parseQueryReply("Gi=31;OK").?);
    try t.expectEqual(QueryResult.failed, parseQueryReply("Gi=31;ENOENT:bad").?);
    try t.expect(parseQueryReply("Gi=7;OK") == null); // someone else's id
    try t.expect(parseQueryReply("Xi=31;OK") == null);
    try t.expect(parseQueryReply("Gi=31") == null);
}

// ---------------------------------------------------------------------------
// Transmission, placement and deletion.
// Upstream: https://sw.kovidgoyal.net/kitty/graphics-protocol/ (read 2026-12-05):
// "Transferring pixel data" (chunking: base64, at most 4096 bytes per chunk,
// every chunk but the last a multiple of 4, `m=1` on all but the last,
// only m and q on later chunks), "Controlling displayed image layout"
// (c, r, C, z, X, Y), "The transmission medium" (t, S, O), "Unicode
// placeholders" (U), "Relative placements" (P, Q, H, V), "Requesting image ids
// from the terminal" (I), "Deleting images" (a=d), "Suppressing responses" (q).
// ---------------------------------------------------------------------------

const Io = std.Io;

/// Largest base64 payload per escape code.
pub const max_chunk = 4096;
/// Raw bytes per chunk: 3 bytes become 4 characters, so 3072 -> 4096.
const raw_per_chunk = max_chunk / 4 * 3;

pub const Format = enum(u8) {
    rgb = 24,
    rgba = 32,
    png = 100,
};

/// What a transmission asks the terminal to do (`a=`).
pub const Action = enum(u8) {
    /// Transmit and display at the cursor.
    transmit_display = 'T',
    /// Transmit and keep the image for later placement; nothing is shown.
    transmit = 't',
    /// Decode and report, without storing or showing anything.
    query = 'q',
};

/// Where the terminal gets the data from (`t=`). For all but `direct` the data
/// given to the encoder is a name, and the terminal must be on the same machine.
/// Send a query (`Action.query`) first to learn whether a medium works.
pub const Medium = enum {
    /// Inside the escape codes.
    direct,
    /// A shared memory object; the data given is its name. The terminal
    /// unlinks it after reading.
    shared_memory,
    /// A regular file; the data given is its path.
    file,
    /// A file the terminal deletes after reading. Its path must contain
    /// `temporary_file_marker` and be in a temporary directory, or the terminal
    /// leaves it.
    temporary_file,

    fn key(m: Medium) []const u8 {
        return switch (m) {
            .direct => "",
            .shared_memory => ",t=s",
            .file => ",t=f",
            .temporary_file => ",t=t",
        };
    }
};

pub const temporary_file_marker = "tty-graphics-protocol";

/// An image, by the id the client chose or by an image number, for which the
/// terminal chooses the id and reports it in its reply. A number means the
/// newest image with that number.
pub const Image = union(enum) {
    id: u32,
    number: u32,

    pub fn writeKey(image: Image, w: *Io.Writer) Io.Writer.Error!void {
        switch (image) {
            .id => |v| try w.print(",i={d}", .{v}),
            .number => |v| try w.print(",I={d}", .{v}),
        }
    }
};

/// Position a placement relative to another one instead of at the cursor. It
/// moves and is deleted with its parent.
pub const Relative = struct {
    image_id: u32,
    placement_id: u32,
    /// Offset in cells from the parent's top left cell.
    columns: i32 = 0,
    rows: i32 = 0,
};

pub const Transmit = struct {
    format: Format,
    action: Action = .transmit_display,
    /// Pixel dimensions, required for `rgb` and `rgba`, ignored for `png`
    /// (the terminal reads them from the PNG data).
    width: u32 = 0,
    height: u32 = 0,
    /// Display area in terminal cells; the terminal scales to fit and keeps the
    /// aspect ratio if only one is given. Null: natural size.
    columns: ?u32 = null,
    rows: ?u32 = null,
    /// Image id, to delete or replace the image later. Null: anonymous.
    id: ?u32 = null,
    /// Image number, instead of `id`: the terminal chooses the id.
    number: ?u32 = null,
    /// How `transmit_display` places the image; see `Placement`.
    placement_id: ?u32 = null,
    crop: ?Crop = null,
    z: ?i32 = null,
    cell_x: u32 = 0,
    cell_y: u32 = 0,
    virtual: bool = false,
    relative: ?Relative = null,
    /// Leave the cursor where it was instead of moving it past the image.
    keep_cursor: bool = false,
    /// Ask the terminal not to reply (`q=2`: suppress failures and successes).
    /// A command-line tool that does not read replies must set this, or the
    /// replies land in the shell's input.
    quiet: bool = true,
    /// Have the terminal report failures (`q=1`) instead of staying silent.
    /// Needs `id` or `number`: a terminal only replies about an image that has
    /// one. The caller must read (or discard) the reply.
    report_errors: bool = false,
    medium: Medium = .direct,
    /// The data (or the file or object it names) is a zlib stream (`o=z`).
    /// PNG then also needs `size`.
    zlib: bool = false,
    /// `S=` and `O=`: how many bytes to read from a file or object, and where
    /// to start. Kitty 0.45 maps the file, so `offset` must be a multiple of the
    /// page size. With `zlib` and PNG, `size` is instead the size of the PNG
    /// before compression, which Kitty needs.
    size: ?u32 = null,
    offset: ?u32 = null,
    /// The data is RGBA pixels to be sent as RGB: every fourth byte is left
    /// out while encoding. Needs `format` `.rgb`, direct, uncompressed.
    drop_alpha: bool = false,
    /// Wrap every command for a multiplexer.
    passthrough: passthrough.Mode = .none,
};

pub const WriteError = Io.Writer.Error || error{InvalidTransmit};

/// Transmit `data` (and by default display it at the cursor, `a=T`), in chunks.
pub fn writeImage(w: *Io.Writer, data: []const u8, t: Transmit) WriteError!void {
    if (t.id != null and t.number != null) return error.InvalidTransmit;
    if (t.report_errors and t.id == null and t.number == null) return error.InvalidTransmit;
    if ((t.columns orelse 1) == 0 or (t.rows orelse 1) == 0) return error.InvalidTransmit;
    if (t.virtual and t.relative != null) return error.InvalidTransmit;
    try checkData(data, .{ .format = t.format, .width = t.width, .height = t.height, .medium = t.medium, .zlib = t.zlib, .size = t.size });
    if (t.drop_alpha and (t.format != .rgb or t.medium != .direct or t.zlib or data.len % 4 != 0)) return error.InvalidTransmit;

    var keys: [max_keys]u8 = undefined;
    var k = Io.Writer.fixed(&keys);
    k.print("a={c},f={d}", .{ @backingInt(t.action), @backingInt(t.format) }) catch unreachable;
    if (t.format != .png) k.print(",s={d},v={d}", .{ t.width, t.height }) catch unreachable;
    writeSourceKeys(&k, t.medium, t.zlib, t.size, t.offset) catch unreachable;
    writeDisplayKeys(&k, .{
        .placement_id = t.placement_id,
        .columns = t.columns,
        .rows = t.rows,
        .crop = t.crop,
        .z = t.z,
        .cell_x = t.cell_x,
        .cell_y = t.cell_y,
        .virtual = t.virtual,
        .relative = t.relative,
    }) catch unreachable;
    if (t.id) |id| k.print(",i={d}", .{id}) catch unreachable;
    if (t.number) |n| k.print(",I={d}", .{n}) catch unreachable;
    if (t.keep_cursor) k.writeAll(",C=1") catch unreachable;

    try writeChunks(w, data, .{
        .first = k.buffered(),
        .quiet = quietKey(t.quiet, t.report_errors),
        .drop_alpha = t.drop_alpha,
        .passthrough = t.passthrough,
    });
}

/// Room for the control keys of any one command.
pub const max_keys = 320;

pub const Data = struct { format: Format, width: u32, height: u32, medium: Medium, zlib: bool, size: ?u32 };

/// The checks shared by image and frame data.
pub fn checkData(data: []const u8, d: Data) error{InvalidTransmit}!void {
    if (data.len == 0) return error.InvalidTransmit;
    if (d.format != .png and (d.width == 0 or d.height == 0)) return error.InvalidTransmit;
    if (d.zlib and d.format == .png and d.size == null) return error.InvalidTransmit;
    if (d.medium == .temporary_file and std.mem.indexOf(u8, data, temporary_file_marker) == null) return error.InvalidTransmit;
}

pub fn writeSourceKeys(k: *Io.Writer, medium: Medium, zlib: bool, size: ?u32, offset: ?u32) Io.Writer.Error!void {
    try k.writeAll(medium.key());
    if (zlib) try k.writeAll(",o=z");
    if (size) |v| try k.print(",S={d}", .{v});
    if (offset) |v| try k.print(",O={d}", .{v});
}

pub fn quietKey(quiet: bool, report_errors: bool) []const u8 {
    return if (report_errors) ",q=1" else if (quiet) ",q=2" else "";
}

pub const Chunks = struct {
    /// Control keys of the first command.
    first: []const u8,
    /// Keys every later command repeats, each ending in a comma.
    later: []const u8 = "",
    quiet: []const u8,
    drop_alpha: bool = false,
    passthrough: passthrough.Mode,
};

/// Write `data` as one command, or as several when it is too long for one.
pub fn writeChunks(w: *Io.Writer, data: []const u8, c: Chunks) Io.Writer.Error!void {
    // Input bytes consumed per chunk: 4096 bytes of RGBA hold 3072 of RGB.
    const per_chunk: usize = if (c.drop_alpha) raw_per_chunk / 3 * 4 else raw_per_chunk;
    var rgb: [raw_per_chunk]u8 = undefined;
    var b64: [max_chunk]u8 = undefined;
    // One escape sequence is built at a time so it can be wrapped as a unit.
    var seq_buf: [max_chunk + max_keys + 32]u8 = undefined;

    var rest = data;
    var first = true;
    while (rest.len > 0) {
        const n = @min(rest.len, per_chunk);
        const last = n == rest.len;
        const part = if (c.drop_alpha) packRgb(&rgb, rest[0..n]) else rest[0..n];
        const encoded = std.base64.standard.Encoder.encode(&b64, part);
        const more: u8 = if (last) 0 else 1;

        var sw = Io.Writer.fixed(&seq_buf);
        sw.writeAll(esc.APC ++ "G") catch unreachable;
        if (first) {
            sw.print("{s}{s},m={d}", .{ c.first, c.quiet, more }) catch unreachable;
        } else {
            sw.print("{s}m={d}{s}", .{ c.later, more, c.quiet }) catch unreachable;
        }
        sw.writeAll(";") catch unreachable;
        sw.writeAll(encoded) catch unreachable;
        sw.writeAll(esc.ST) catch unreachable;
        try passthrough.write(w, c.passthrough, sw.buffered());

        rest = rest[n..];
        first = false;
    }
}

/// Copy the RGB part of RGBA pixels into `out`, which holds three quarters
/// as many bytes; returns what was written.
pub fn packRgb(out: []u8, rgba: []const u8) []u8 {
    var o: usize = 0;
    var i: usize = 0;
    while (i + 4 <= rgba.len) : (i += 4) {
        out[o..][0..3].* = rgba[i..][0..3].*;
        o += 3;
    }
    return out[0..o];
}

pub const Crop = struct { x: u32, y: u32, width: u32, height: u32 };

/// A `z` that puts a picture under text and coloured cell backgrounds.
pub const under_background: i32 = std.math.minInt(i32) / 2 - 1;

pub const Placement = struct {
    /// Placement id, to address this placement later. Null: anonymous.
    placement_id: ?u32 = null,
    columns: ?u32 = null,
    rows: ?u32 = null,
    /// Source rectangle in pixels; the rest of the image is not shown.
    crop: ?Crop = null,
    /// Stacking order (`z=`). Below `under_background` the picture also lies
    /// under cells that have a background colour of their own.
    z: ?i32 = null,
    /// Pixel offset inside the first cell (`X=`, `Y=`), smaller than a cell.
    cell_x: u32 = 0,
    cell_y: u32 = 0,
    /// A virtual placement (`U=1`): nothing is shown until `placeholder` cells
    /// for the image are printed. Cannot also be `relative`.
    virtual: bool = false,
    relative: ?Relative = null,
    keep_cursor: bool = true,
    /// Ask the terminal not to reply.
    quiet: bool = true,
};

fn writeDisplayKeys(k: *Io.Writer, p: Placement) Io.Writer.Error!void {
    if (p.virtual) try k.writeAll(",U=1");
    if (p.placement_id) |v| try k.print(",p={d}", .{v});
    if (p.columns) |v| try k.print(",c={d}", .{v});
    if (p.rows) |v| try k.print(",r={d}", .{v});
    if (p.crop) |c| try k.print(",x={d},y={d},w={d},h={d}", .{ c.x, c.y, c.width, c.height });
    if (p.cell_x != 0) try k.print(",X={d}", .{p.cell_x});
    if (p.cell_y != 0) try k.print(",Y={d}", .{p.cell_y});
    if (p.z) |v| try k.print(",z={d}", .{v});
    if (p.relative) |r| {
        try k.print(",P={d},Q={d}", .{ r.image_id, r.placement_id });
        if (r.columns != 0) try k.print(",H={d}", .{r.columns});
        if (r.rows != 0) try k.print(",V={d}", .{r.rows});
    }
}

/// Place a previously transmitted image at the cursor (`a=p`).
pub fn writePlace(w: *Io.Writer, id: u32, p: Placement, mode: passthrough.Mode) Io.Writer.Error!void {
    return writePlaceImage(w, .{ .id = id }, p, mode);
}

/// As `writePlace`, for an image known by id or by number.
pub fn writePlaceImage(w: *Io.Writer, image: Image, p: Placement, mode: passthrough.Mode) Io.Writer.Error!void {
    var buf: [max_keys]u8 = undefined;
    var sw = Io.Writer.fixed(&buf);
    sw.writeAll(esc.APC ++ "Ga=p") catch unreachable;
    image.writeKey(&sw) catch unreachable;
    writeDisplayKeys(&sw, p) catch unreachable;
    if (p.keep_cursor) sw.writeAll(",C=1") catch unreachable;
    if (p.quiet) sw.writeAll(",q=2") catch unreachable;
    sw.writeAll(esc.ST) catch unreachable;
    try passthrough.write(w, mode, sw.buffered());
}

/// A screen cell, counted from 1 like cursor positions.
pub const Cell = struct { x: u32, y: u32 };

/// What to delete (`d=`). Virtual placements are only matched by `image`,
/// `number` and `id_range`.
pub const Delete = union(enum) {
    /// Every placement on the screen.
    visible,
    /// An image's placements, or one of them.
    image: struct { id: u32, placement: ?u32 = null },
    /// The same for the newest image with a number.
    number: struct { number: u32, placement: ?u32 = null },
    /// Placements under the cursor.
    at_cursor,
    /// An image's animation frames, naming none. Kitty 0.45.0 removes one
    /// frame per command, here the first; with `free` and no frame left to
    /// remove, it deletes the image.
    frames: Image,
    /// One animation frame, numbered from 1. The protocol document does not
    /// give a key for this; Kitty 0.45.0 reads it from `r` (observed).
    frame: struct { image: Image, number: u32 },
    /// Placements covering a cell.
    cell: Cell,
    /// Placements covering a cell and having this z-index.
    cell_z: struct { x: u32, y: u32, z: i32 },
    /// Images with ids from `first` to `last` (Kitty 0.33).
    id_range: struct { first: u32, last: u32 },
    column: u32,
    row: u32,
    z: i32,
};

/// Delete placements (`a=d`). With `free`, image data that nothing else refers
/// to is freed too; without it the image can be placed again.
pub fn writeDelete(w: *Io.Writer, what: Delete, free: bool, quiet: bool, mode: passthrough.Mode) Io.Writer.Error!void {
    var buf: [128]u8 = undefined;
    var sw = Io.Writer.fixed(&buf);
    const letter: u8 = switch (what) {
        .visible => 'a',
        .image => 'i',
        .number => 'n',
        .at_cursor => 'c',
        .frames, .frame => 'f',
        .cell => 'p',
        .cell_z => 'q',
        .id_range => 'r',
        .column => 'x',
        .row => 'y',
        .z => 'z',
    };
    sw.print(esc.APC ++ "Ga=d,d={c}", .{if (free) std.ascii.toUpper(letter) else letter}) catch unreachable;
    switch (what) {
        .visible, .at_cursor => {},
        .image => |v| {
            sw.print(",i={d}", .{v.id}) catch unreachable;
            if (v.placement) |p| sw.print(",p={d}", .{p}) catch unreachable;
        },
        .number => |v| {
            sw.print(",I={d}", .{v.number}) catch unreachable;
            if (v.placement) |p| sw.print(",p={d}", .{p}) catch unreachable;
        },
        .frames => |image| image.writeKey(&sw) catch unreachable,
        .frame => |v| {
            v.image.writeKey(&sw) catch unreachable;
            sw.print(",r={d}", .{v.number}) catch unreachable;
        },
        .cell => |v| sw.print(",x={d},y={d}", .{ v.x, v.y }) catch unreachable,
        .cell_z => |v| sw.print(",x={d},y={d},z={d}", .{ v.x, v.y, v.z }) catch unreachable,
        .id_range => |v| sw.print(",x={d},y={d}", .{ v.first, v.last }) catch unreachable,
        .column => |v| sw.print(",x={d}", .{v}) catch unreachable,
        .row => |v| sw.print(",y={d}", .{v}) catch unreachable,
        .z => |v| sw.print(",z={d}", .{v}) catch unreachable,
    }
    if (quiet) sw.writeAll(",q=2") catch unreachable;
    sw.writeAll(esc.ST) catch unreachable;
    try passthrough.write(w, mode, sw.buffered());
}

/// Delete every placement visible on screen and free the image data (`a=d,d=A`).
pub fn writeDeleteAll(w: *Io.Writer, quiet: bool, mode: passthrough.Mode) Io.Writer.Error!void {
    return writeDelete(w, .visible, true, quiet, mode);
}

/// Delete the image with `id` and free its data (`a=d,d=I,i=ID`).
pub fn writeDeleteImage(w: *Io.Writer, id: u32, quiet: bool, mode: passthrough.Mode) Io.Writer.Error!void {
    return writeDelete(w, .{ .image = .{ .id = id } }, true, quiet, mode);
}

test "small PNG goes out in one chunk" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, "abc", .{ .format = .png, .columns = 40 });
    try t.expectEqualStrings("\x1b_Ga=T,f=100,c=40,q=2,m=0;YWJj\x1b\\", aw.written());
}

test "large payload is chunked per the protocol and round-trips" {
    const t = std.testing;
    const data = try t.allocator.alloc(u8, 10_000);
    defer t.allocator.free(data);
    for (data, 0..) |*b, i| b.* = @truncate(i * 31);

    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, data, .{ .format = .png, .quiet = false });

    var decoded: std.ArrayList(u8) = .empty;
    defer decoded.deinit(t.allocator);
    var s = reply.Scanner.init(aw.written());
    var count: usize = 0;
    var saw_last = false;
    while (s.next()) |item| {
        const body = item.apc;
        try t.expect(!saw_last); // nothing after the m=0 chunk
        const semi = std.mem.indexOfScalar(u8, body, ';').?;
        const control = body[1..semi];
        const payload = body[semi + 1 ..];
        try t.expect(payload.len <= max_chunk);
        const last = std.mem.endsWith(u8, control, "m=0");
        if (!last) {
            try t.expect(std.mem.endsWith(u8, control, "m=1"));
            try t.expect(payload.len % 4 == 0);
        }
        if (count == 0) {
            try t.expect(std.mem.startsWith(u8, control, "a=T,f=100"));
        } else {
            try t.expect(std.mem.eql(u8, control, "m=1") or std.mem.eql(u8, control, "m=0")); // only m (and q)
        }
        const old = decoded.items.len;
        const size = try std.base64.standard.Decoder.calcSizeForSlice(payload);
        try decoded.resize(t.allocator, old + size);
        try std.base64.standard.Decoder.decode(decoded.items[old..], payload);
        saw_last = last;
        count += 1;
    }
    try t.expectEqual(@as(usize, 4), count); // ceil(10000 / 3072)
    try t.expect(saw_last);
    try t.expectEqualSlices(u8, data, decoded.items);
}

test "raw pixels need dimensions; options are validated" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "x", .{ .format = .rgba }));
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "", .{ .format = .png }));
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "x", .{ .format = .png, .columns = 0 }));
    try writeImage(&aw.writer, "xyz", .{ .format = .rgb, .width = 1, .height = 1, .id = 7, .keep_cursor = true });
    try t.expectEqualStrings("\x1b_Ga=T,f=24,s=1,v=1,i=7,C=1,q=2,m=0;eHl6\x1b\\", aw.written());
}

test "drop_alpha sends the same bytes as packing first" {
    const t = std.testing;
    var px: [3000 * 4]u8 = undefined; // three chunks
    for (&px, 0..) |*b, i| b.* = @truncate(i * 13);
    var rgb: [3000 * 3]u8 = undefined;
    _ = packRgb(&rgb, &px);
    var a: Io.Writer.Allocating = .init(t.allocator);
    defer a.deinit();
    var b: Io.Writer.Allocating = .init(t.allocator);
    defer b.deinit();
    try writeImage(&a.writer, &px, .{ .format = .rgb, .width = 3000, .height = 1, .drop_alpha = true });
    try writeImage(&b.writer, &rgb, .{ .format = .rgb, .width = 3000, .height = 1 });
    try t.expectEqualStrings(b.written(), a.written());
}

test "shared memory and zlib keys" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, "/ab", .{ .format = .rgb, .width = 1, .height = 1, .medium = .shared_memory });
    try writeImage(&aw.writer, "abc", .{ .format = .rgba, .width = 1, .height = 1, .zlib = true });
    try t.expectEqualStrings("\x1b_Ga=T,f=24,s=1,v=1,t=s,q=2,m=0;L2Fi\x1b\\\x1b_Ga=T,f=32,s=1,v=1,o=z,q=2,m=0;YWJj\x1b\\", aw.written());
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "abc", .{ .format = .png, .zlib = true }));
}

test "delete commands" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeDeleteAll(&aw.writer, true, .none);
    try writeDeleteImage(&aw.writer, 5, false, .none);
    try t.expectEqualStrings("\x1b_Ga=d,d=A,q=2\x1b\\\x1b_Ga=d,d=I,i=5\x1b\\", aw.written());
}

test "tmux passthrough wraps each chunk separately and keeps the payload intact" {
    const t = std.testing;
    const data = try t.allocator.alloc(u8, 7000);
    defer t.allocator.free(data);
    for (data, 0..) |*b, i| b.* = @truncate(i * 7);
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, data, .{ .format = .png, .passthrough = .tmux });

    // Undo the wrapping: split on the envelope, halve the doubled ESCs, and
    // the result must be exactly what the unwrapped encoder produces.
    var plain: Io.Writer.Allocating = .init(t.allocator);
    defer plain.deinit();
    try writeImage(&plain.writer, data, .{ .format = .png });

    var unwrapped: std.ArrayList(u8) = .empty;
    defer unwrapped.deinit(t.allocator);
    var rest = aw.written();
    var envelopes: usize = 0;
    while (rest.len > 0) {
        try t.expect(std.mem.startsWith(u8, rest, "\x1bPtmux;"));
        // The envelope ends at the last "ESC \" that is not part of a doubled pair.
        var i: usize = 7;
        var close: usize = rest.len;
        while (i < rest.len) : (i += 1) {
            if (rest[i] == 0x1b) {
                if (rest[i + 1] == 0x1b) {
                    try unwrapped.append(t.allocator, 0x1b);
                    i += 1;
                } else {
                    try t.expectEqual(@as(u8, '\\'), rest[i + 1]);
                    close = i + 2;
                    break;
                }
            } else try unwrapped.append(t.allocator, rest[i]);
        }
        envelopes += 1;
        rest = rest[close..];
    }
    try t.expectEqual(@as(usize, 3), envelopes); // ceil(7000 / 3072)
    try t.expectEqualSlices(u8, plain.written(), unwrapped.items);
}

test "reply parsing" {
    const t = std.testing;
    const ok = parseReply("Gi=41,p=2;OK").?;
    try t.expectEqual(@as(?u32, 41), ok.id);
    try t.expectEqual(@as(?u32, 2), ok.placement);
    try t.expect(ok.ok);
    const bad = parseReply("Gi=41;ENOENT:no such image").?;
    try t.expect(!bad.ok);
    try t.expectEqualStrings("ENOENT:no such image", bad.message);
    try t.expect(parseReply("Xi=1;OK") == null);
    try t.expect(parseReply("Gi=abc;OK") == null);
    try t.expect(parseReply("Gi=1") == null);
}

test "transmit-only and query actions, and placement" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, "abc", .{ .format = .png, .action = .transmit, .id = 41, .quiet = false });
    try writeImage(&aw.writer, "abc", .{ .format = .png, .action = .query, .id = 42, .quiet = false });
    try writePlace(&aw.writer, 41, .{ .placement_id = 2, .columns = 4, .rows = 2, .crop = .{ .x = 1, .y = 2, .width = 3, .height = 4 }, .quiet = false }, .none);
    try t.expectEqualStrings(
        "\x1b_Ga=t,f=100,i=41,m=0;YWJj\x1b\\" ++
            "\x1b_Ga=q,f=100,i=42,m=0;YWJj\x1b\\" ++
            "\x1b_Ga=p,i=41,p=2,c=4,r=2,x=1,y=2,w=3,h=4,C=1\x1b\\",
        aw.written(),
    );
}

fn expectWritten(aw: *Io.Writer.Allocating, want: []const u8) !void {
    try std.testing.expectEqualStrings(want, aw.written());
    aw.clearRetainingCapacity();
}

test "file media" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, "/ab", .{ .format = .png, .medium = .file, .size = 80, .offset = 10 });
    try expectWritten(&aw, "\x1b_Ga=T,f=100,t=f,S=80,O=10,q=2,m=0;L2Fi\x1b\\");
    try writeImage(&aw.writer, "/tmp/tty-graphics-protocol", .{ .format = .png, .medium = .temporary_file });
    try t.expect(std.mem.startsWith(u8, aw.written(), "\x1b_Ga=T,f=100,t=t,q=2,m=0;"));
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "/tmp/other", .{ .format = .png, .medium = .temporary_file }));
}

test "image numbers" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writeImage(&aw.writer, "abc", .{ .format = .png, .number = 13, .action = .transmit, .quiet = false });
    try expectWritten(&aw, "\x1b_Ga=t,f=100,I=13,m=0;YWJj\x1b\\");
    try writePlaceImage(&aw.writer, .{ .number = 13 }, .{}, .none);
    try expectWritten(&aw, "\x1b_Ga=p,I=13,C=1,q=2\x1b\\");
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "abc", .{ .format = .png, .id = 1, .number = 2 }));
    const r = parseReply("Gi=99,I=13;OK").?;
    try t.expectEqual(@as(?u32, 99), r.id);
    try t.expectEqual(@as(?u32, 13), r.number);
}

test "cell offsets, virtual and relative placements" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    try writePlace(&aw.writer, 4, .{ .cell_x = 3, .cell_y = 4, .z = -1 }, .none);
    try expectWritten(&aw, "\x1b_Ga=p,i=4,X=3,Y=4,z=-1,C=1,q=2\x1b\\");
    try writePlace(&aw.writer, 4, .{ .virtual = true, .columns = 2, .rows = 2 }, .none);
    try expectWritten(&aw, "\x1b_Ga=p,i=4,U=1,c=2,r=2,C=1,q=2\x1b\\");
    try writePlace(&aw.writer, 4, .{ .placement_id = 1, .relative = .{ .image_id = 7, .placement_id = 8, .columns = -2, .rows = 1 } }, .none);
    try expectWritten(&aw, "\x1b_Ga=p,i=4,p=1,P=7,Q=8,H=-2,V=1,C=1,q=2\x1b\\");
    try t.expectError(error.InvalidTransmit, writeImage(&aw.writer, "abc", .{ .format = .png, .virtual = true, .relative = .{ .image_id = 1, .placement_id = 1 } }));
}

test "every delete form" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    const cases = [_]struct { Delete, bool, []const u8 }{
        .{ .visible, false, "d=a" },
        .{ .{ .image = .{ .id = 10, .placement = 7 } }, false, "d=i,i=10,p=7" },
        .{ .{ .number = .{ .number = 3 } }, true, "d=N,I=3" },
        .{ .at_cursor, true, "d=C" },
        .{ .{ .frames = .{ .id = 5 } }, false, "d=f,i=5" },
        .{ .{ .frame = .{ .image = .{ .id = 5 }, .number = 3 } }, false, "d=f,i=5,r=3" },
        .{ .{ .frame = .{ .image = .{ .number = 7 }, .number = 2 } }, true, "d=F,I=7,r=2" },
        .{ .{ .cell = .{ .x = 3, .y = 4 } }, false, "d=p,x=3,y=4" },
        .{ .{ .cell_z = .{ .x = 3, .y = 4, .z = -1 } }, true, "d=Q,x=3,y=4,z=-1" },
        .{ .{ .id_range = .{ .first = 2, .last = 9 } }, false, "d=r,x=2,y=9" },
        .{ .{ .column = 6 }, false, "d=x,x=6" },
        .{ .{ .row = 6 }, true, "d=Y,y=6" },
        .{ .{ .z = -1 }, true, "d=Z,z=-1" },
    };
    for (cases) |case| {
        try writeDelete(&aw.writer, case[0], case[1], false, .none);
        var want: [64]u8 = undefined;
        try expectWritten(&aw, try std.fmt.bufPrint(&want, "\x1b_Ga=d,{s}\x1b\\", .{case[2]}));
    }
}

test "the longest control data fits" {
    const t = std.testing;
    var aw: Io.Writer.Allocating = .init(t.allocator);
    defer aw.deinit();
    const m = std.math.maxInt(u32);
    const lowest = std.math.minInt(i32);
    const data: [3072]u8 = @splat('a');
    try writeImage(&aw.writer, &data, .{
        .format = .rgba,
        .width = m,
        .height = m,
        .medium = .shared_memory,
        .zlib = true,
        .size = m,
        .offset = m,
        .placement_id = m,
        .columns = m,
        .rows = m,
        .crop = .{ .x = m, .y = m, .width = m, .height = m },
        .cell_x = m,
        .cell_y = m,
        .z = lowest,
        .relative = .{ .image_id = m, .placement_id = m, .columns = lowest, .rows = lowest },
        .number = m,
        .keep_cursor = true,
    });
    try t.expect(std.mem.endsWith(u8, aw.written(), "\x1b\\"));
}
