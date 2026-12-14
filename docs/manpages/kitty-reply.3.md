# NAME

kitty.reply - incremental scanner for terminal reply sequences

# SYNOPSIS

    pub const Scanner = struct { buf: []const u8, pos: usize = 0 };
    pub fn Scanner.init(buf: []const u8) Scanner
    pub fn Scanner.next(s: *Scanner) ?Reply
    pub fn parseParams(text: []const u8, out: []u32) ?[]const u32

# DESCRIPTION

Splits a buffer into control sequences without interpreting them. `next`
returns, one at a time: `.csi{params, intermediates, final}`, `.dcs`, `.osc`,
`.apc` (bodies between introducer and ST; OSC also ends at BEL), `.other` (one
stray byte, so garbage never stalls the scan), or `.incomplete` (the buffer ends
inside a sequence; the scan position moves to the end). `null` means the
buffer is exhausted. Slices borrow from the input. A malformed CSI yields
`.other(ESC)` and the rest is rescanned as bytes.

Sequence shapes: ECMA-48 section 5.4; CSI parameters 0x30-0x3F, intermediates
0x20-0x2F, final 0x40-0x7E. A bare ESC at the very end is `.incomplete`.

`parseParams` parses `;`-separated decimals (private marker removed first)
into `out`; empty fields are 0, parameters beyond `out.len` are dropped, a
non-numeric field returns null.

# EXAMPLE

```zig
var s = kitty.reply.Scanner.init(received);
while (s.next()) |item| switch (item) {
    .apc => |body| if (kitty.graphics.parseReply(body)) |r| handle(r),
    .incomplete => break, // read more and rescan from the start
    else => {},
};
```

# SEE ALSO

kitty(3), kitty-detect(3), kitty-graphics(3)
