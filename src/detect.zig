// SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
//! Does the terminal support the graphics protocol?
//!
//! Write `request`, then feed everything read from the terminal to `check`
//! until it stops saying `incomplete`. The request is the graphics query
//! followed by a Primary Device Attributes request (`CSI c`), which practically
//! every terminal answers. Replies come in order, so an attributes reply with no
//! graphics reply before it means the query was ignored. This is the method the
//! protocol document suggests ("Querying support and available transmission
//! mediums", https://sw.kovidgoyal.net/kitty/graphics-protocol/).
//!
//! The caller owns the terminal: raw mode, a time limit for a terminal that
//! answers nothing, and giving back any typed input mixed into the replies.

const std = @import("std");
const esc = @import("escape.zig");
const reply = @import("reply.zig");
const graphics = @import("graphics.zig");

pub const request = graphics.query_request ++ esc.CSI ++ "c";

pub const Result = enum {
    supported,
    unsupported,
    /// Read more. If no more arrives in time, treat it as unsupported.
    incomplete,
};

/// `received` is everything read since `request` was written. The answer is
/// final only once the attributes reply is in, so that no reply is left over to
/// appear as typed input.
pub fn check(received: []const u8) Result {
    var scanner = reply.Scanner.init(received);
    var ok = false;
    while (scanner.next()) |item| switch (item) {
        .apc => |body| if (graphics.parseQueryReply(body)) |r| {
            ok = r == .ok;
        },
        .csi => |c| if (c.final == 'c' and std.mem.startsWith(u8, c.params, "?")) {
            return if (ok) .supported else .unsupported;
        },
        else => {},
    };
    return .incomplete;
}

test "request bytes" {
    try std.testing.expectEqualStrings("\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\\x1b[c", request);
}

test "results" {
    const t = std.testing;
    try t.expectEqual(Result.supported, check("\x1b_Gi=31;OK\x1b\\\x1b[?62;4c"));
    try t.expectEqual(Result.unsupported, check("\x1b[?62;4c"));
    try t.expectEqual(Result.unsupported, check("\x1b_Gi=31;ENOTSUPPORTED\x1b\\\x1b[?62c"));
    try t.expectEqual(Result.unsupported, check("\x1b_Gi=7;OK\x1b\\\x1b[?62c")); // not our query
    try t.expectEqual(Result.incomplete, check(""));
    try t.expectEqual(Result.incomplete, check("\x1b_Gi=31;OK\x1b\\"));
    try t.expectEqual(Result.incomplete, check("\x1b_Gi=31;OK\x1b\\\x1b[?6"));
    try t.expectEqual(Result.supported, check("ls\r\x1b_Gi=31;OK\x1b\\x\x1b[?62c")); // typing mixed in
}
