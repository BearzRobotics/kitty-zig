// SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception
//! kitty-zig: the Kitty terminal graphics protocol in pure Zig.

pub const graphics = @import("graphics.zig");
pub const detect = @import("detect.zig");
pub const passthrough = @import("passthrough.zig");
pub const reply = @import("reply.zig");
pub const escape = @import("escape.zig");

test {
    _ = graphics;
    _ = detect;
    _ = passthrough;
    _ = reply;
    _ = escape;
}
