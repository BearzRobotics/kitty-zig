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

Every part of the protocol document as shipped with Kitty 0.45.0.

| Part | In |
|---|---|
| Support query | `detect` |
| Formats: PNG, RGB, RGBA, zlib data (you compress it) | `graphics.Transmit` |
| Transfer: inline in chunks, file, temporary file, shared memory (you create the file or object) | `graphics.Medium` |
| Image ids and image numbers | `graphics.Image` |
| Placement: cells, source rectangle, offset in a cell, z-index, cursor movement, placement ids | `graphics.Placement` |
| Relative placements | `graphics.Relative` |
| Unicode placeholders (virtual placements and the cells) | `placeholder` |
| Deletion, all forms | `graphics.writeDelete` |
| Animation: frames, playback control, composition | `animation` |
| Replies | `graphics.parseReply`, `reply.Scanner` |
| tmux | `passthrough` |

GNU screen passthrough is not implemented.

## What terminals do

Observed with the scenes in `tests/` on Linux, 2026-12-08. Other terminals and
versions were not tried.

| | Kitty 0.45.0 | Ghostty 1.3.1 |
|---|---|---|
| Support query, file, temporary file, shared memory | yes | yes |
| `size` and `offset` on a file | yes, offset page-aligned | rejected |
| Image numbers, offset in a cell | yes | yes |
| Unicode placeholders | yes | yes |
| Relative placements | yes | ignored: shown at the cursor |
| Animation | yes | no |
| Delete by column, row, z-index | yes | yes |
| Delete by cell, cell and z, cursor, id range | yes | removed more than named |

A terminal that ignores a feature may still answer `OK`.

Also seen:

- Kitty removes one animation frame per delete command: the one named
  (`Delete.frame`), or the first (`Delete.frames`).
- Kitty answers `OK` to a relative placement made while transmitting, even when
  the parent does not exist. Place it with `writePlaceImage` to get `ENOPARENT`.
- Kitty gave no reply to composing onto a frame that does not exist.
- Ghostty gave no reply to animation commands for an image that does not exist.
- With an offset in a cell and a size in cells, Kitty shrank the picture by the
  offset; Ghostty moved it without shrinking.

## Documentation

Manual pages (section 3 style, Markdown) are in `docs/manpages/`: start with
`kitty.3.md`, which links `kitty-graphics.3.md`, `kitty-animation.3.md`,
`kitty-placeholder.3.md`, `kitty-detect.3.md`, `kitty-reply.3.md`,
`kitty-passthrough.3.md` and `kitty-escape.3.md`.

## Build and test

```
zig build test
zig build scenes && tests/terminal.py media   # in the terminal to be checked
```

The scenes are `detect`, `media`, `frames` and `delete`.

## License

Copyright (c) 2026 Dakota James Owen Keeler.

kitty-zig is free software under the GNU Lesser General Public License, version
2.1 or (at your option) any later version, with the Simple Library Usage
Exception (`LGPL-2.1-or-later WITH Simple-Library-Usage-exception`). The
exception lets you link it, also statically, into a program under terms of your
choice, if you give prominent notice that the program uses kitty-zig, and
include its copyright notice among any the program displays. It comes with no
warranty. See `LICENSE`.
