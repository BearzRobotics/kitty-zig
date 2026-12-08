# kitty-zig

The [Kitty terminal graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/)
as a pure-Zig library. It writes commands to a `std.Io.Writer` and parses the
terminal's replies from bytes you have read; it never touches the terminal
itself. Requires Zig 0.17. The code started in util-terminal.

```zig
const kitty = @import("kitty");

// Is it supported? Write the request, then read until the answer is final.
try out.writeAll(kitty.detect.request);
// ... kitty.detect.check(received) -> .supported / .unsupported / .incomplete

try kitty.graphics.writeImage(out, png_bytes, .{ .format = .png, .columns = 40, .id = 7 });
try kitty.graphics.writeDeleteImage(out, 7, true, .none);
```

## Supported

| Part | State |
|---|---|
| Support query | yes |
| Formats | PNG, RGB, RGBA; zlib data (you compress it) |
| Transfer | inline in chunks, shared memory (you create the object) |
| Placement | cells, source rectangle, z-index, cursor movement, placement ids |
| Deletion | all, or one image by id |
| Replies | parsed |
| tmux | passthrough wrapping |

## Not yet supported

File and temporary-file transfer, image numbers, pixel offsets inside a cell,
the other deletion forms, relative placements, Unicode placeholders, animation.

## Build and test

```
zig build test
```

## License

Copyright (c) 2026 Dakota James Owen Keeler.

kitty-zig is free software under the GNU Lesser General Public License, version
2.1 or (at your option) any later version, with the Simple Library Usage
Exception (`LGPL-2.1-or-later WITH Simple-Library-Usage-exception`). The
exception lets you link it, also statically, into a program under terms of your
choice, if you give prominent notice that the program uses kitty-zig, and
include its copyright notice among any the program displays. It comes with no
warranty. See `LICENSE`.
