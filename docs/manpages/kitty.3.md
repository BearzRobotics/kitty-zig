# NAME

kitty - Kitty terminal graphics protocol library for Zig (overview)

# SYNOPSIS

    const kitty = @import("kitty");

    try out.writeAll(kitty.detect.request);                  // ask
    // ... read replies ...; kitty.detect.check(received)    // decide
    try kitty.graphics.writeImage(out, png, .{ .format = .png, .columns = 40, .id = 7 });
    try kitty.graphics.writeDeleteImage(out, 7, true, .none);

Build integration (`build.zig.zon` dependency named `kitty`, then):

    const kitty = b.dependency("kitty", .{ .target = target, .optimize = optimize });
    exe.root_module.addImport("kitty", kitty.module("kitty"));

# DESCRIPTION

kitty-zig encodes the Kitty graphics protocol
(https://sw.kovidgoyal.net/kitty/graphics-protocol/, as shipped with Kitty
0.45.0) and parses the terminal's replies. It is a library, not a program: it
has no command line, no configuration file, no environment variables, no
global state and no allocator use. It never opens, reads or configures the
terminal. Every function either writes bytes to a `std.Io.Writer` you supply,
or parses bytes you have already read.

The caller owns everything around that: raw mode, reading replies, time
limits, and handing back typed input that arrived mixed into replies.

Requires Zig 0.17 (`minimum_zig_version` in `build.zig.zon`). Pure Zig, no C,
no libc dependency, no operating-system calls.

# MODULES

| Namespace | Manual | Purpose |
|---|---|---|
| `kitty.graphics` | kitty-graphics(3) | Transmit, place, delete images; parse replies. |
| `kitty.animation` | kitty-animation(3) | Frames, playback control, composition. |
| `kitty.placeholder` | kitty-placeholder(3) | Unicode placeholder cells for virtual placements. |
| `kitty.detect` | kitty-detect(3) | Support check using the query plus Primary Device Attributes. |
| `kitty.reply` | kitty-reply(3) | Generic escape-sequence scanner for terminal replies. |
| `kitty.passthrough` | kitty-passthrough(3) | tmux wrapping of any control sequence. |
| `kitty.escape` | kitty-escape(3) | Introducer and terminator constants. |

# DATA FLOW

```text
 your program                  kitty-zig                         terminal
 ------------                  ---------                         --------
 pixels / PNG / path  ---->  graphics.writeImage   --APC chunks-->  decode,
 Placement, Delete    ---->  writePlace/Delete     ------------->  store, show
                             animation.write*
                             passthrough (optional tmux wrap)
 bytes you read       <----  reply.Scanner         <--APC/CSI-----  replies
                             graphics.parseReply
                             detect.check
```

Commands are written with the `q=2` flag by default, which asks the terminal
not to reply. Replies therefore only exist when you set `quiet = false` or
`report_errors = true` (graphics) or use `detect`.

# CONVENTIONS

Optional fields (`?u32`) left `null` are not sent, and the terminal's
default applies. Fields with a numeric default (`cell_x = 0`) are sent only
when non-zero. The protocol key each field maps to is given in the field's
manual as `(k=)`.

All identifiers are 32-bit unsigned (`u32`); `z` indexes are `i32`. Ids and
numbers of zero are not validated by the library; the protocol treats id 0 as
"none".

# WIRE FORMAT

One command is an APC string:

```text
ESC _ G  <control keys> ; <base64 payload>  ESC \
|  |  |   k=v,k=v,...      0..4096 chars      |
|  |  +-- "G" selects the graphics protocol   +-- ST (escape.ST)
|  +----- APC (escape.APC)
+-------- 0x1b
```

Limits enforced by the encoder:

| Limit | Value | Where |
|---|---|---|
| Payload per escape code | 4096 base64 characters (`graphics.max_chunk`) | `writeChunks` |
| Raw bytes per chunk | 3072 (4096 / 4 * 3); 4096 RGBA bytes with `drop_alpha` | `writeChunks` |
| Control keys per command | 320 bytes (`graphics.max_keys`); the largest possible set fits (tested) | `writeImage`, `writeFrame` |
| Chunk rule | every chunk but the last is a multiple of 4 base64 characters and carries `m=1`; later chunks carry only `m` (and `q`; frames also `a=f`) | `writeChunks` |
| Placeholder row/column | 297 (`placeholder.diacritics.len`) | `placeholder` |

The library does not limit total image size; memory use is constant
(stack buffers of about 12 KiB per call) and independent of image size, since
data is encoded chunk by chunk.

# ERRORS

| Error | From | Meaning |
|---|---|---|
| `Io.Writer.Error` | every writer function | The writer failed. Output may be partial: some chunks of a multi-chunk image may already have been written. The terminal then waits for the rest; see TROUBLESHOOTING. |
| `error.InvalidTransmit` | `writeImage`, `writeFrame` | The options contradict each other or data is missing; nothing was written. See kitty-graphics(3) for the exact list. |
| `error.InvalidPlaceholder` | `placeholder.writeRow` | Id zero, placement over 24 bits, columns over 297 or row over 296. |

Terminal replies are values (`graphics.Reply`), not Zig errors. A reply
message other than `OK` starts with a protocol code such as `ENOENT`,
`EINVAL`, `EBADF`, `ENOPARENT`; the text after the colon comes from the
terminal.

# TERMINAL BEHAVIOUR

Observed with `tests/scenes.zig` on Linux, 2026-12-08; other terminals and
versions were not tried. The README holds the full table. In short: Kitty 0.45.0
implements everything; Ghostty 1.3.1 lacks animation, ignores relative
placements, rejects `size`/`offset` on a file, and deletes more than named for
some delete forms. A terminal that ignores a feature may still answer `OK`, so
a reply of `OK` does not prove the picture appeared.

# EXAMPLES

Detect, show a PNG, remove it:

```zig
const kitty = @import("kitty");

try out.writeAll(kitty.detect.request);
try out.flush();
// Read from the terminal (raw mode, with a timeout) into `buf`, then:
switch (kitty.detect.check(buf[0..n])) {
    .supported => {},
    .unsupported => return error.NoGraphics,
    .incomplete => {}, // read more; on timeout treat as unsupported
}
try kitty.graphics.writeImage(out, png_bytes, .{ .format = .png, .columns = 40, .id = 7 });
try kitty.graphics.writeDeleteImage(out, 7, true, .none);
try out.flush();
```

Inside tmux (needs `set -g allow-passthrough on`):

```zig
try kitty.graphics.writeImage(out, png_bytes, .{ .format = .png, .passthrough = .tmux });
```

# TROUBLESHOOTING

```text
Nothing appears?
  |-- Run the support check (kitty-detect(3)).  unsupported --> terminal lacks the protocol.
  |-- In tmux?  --> set passthrough = .tmux and "allow-passthrough on".
  |-- Did you flush the writer?  --> Io.Writer buffers; call flush().
  |-- quiet = true hides errors --> set report_errors = true and an id, read the reply.
  `-- Reply EBADF/ENOENT with file media --> the terminal could not read the path
      (not the same machine/container, or relative path).
```

A multi-chunk image interrupted by a writer error leaves the terminal in the
middle of a transmission; later keystrokes may be consumed. Reset with
`writeDeleteAll`, or by the terminal's reset.

# SECURITY CONSIDERATIONS

Reply bytes come from the terminal, but may include anything a program with
write access to the tty or text the user displays can inject; treat parsed
replies as untrusted. File, temporary-file and shared-memory media cause the
terminal to read local paths you name; never build those names from untrusted
input. Temporary files are deleted by the terminal only if the path contains
`tty-graphics-protocol` (enforced by the encoder); shared memory objects are
unlinked by the terminal.

# LIMITATIONS

GNU screen passthrough is not implemented. Compression (zlib) and file/shared
memory creation are the caller's job. Pixel data length is not checked against
`width * height * bytes-per-pixel`.

# SEE ALSO

kitty-graphics(3), kitty-animation(3), kitty-placeholder(3), kitty-detect(3),
kitty-reply(3), kitty-passthrough(3), kitty-escape(3);
https://sw.kovidgoyal.net/kitty/graphics-protocol/ ; README.md; CHANGELOG.md

# COPYRIGHT

Copyright (c) 2026 Dakota James Owen Keeler.
SPDX-License-Identifier: LGPL-2.1-or-later WITH Simple-Library-Usage-exception.

# LICENSE

LGPL-2.1-or-later with the Simple Library Usage Exception; see `LICENSE`.

# VERSION

Describes kitty-zig as of 0.2.0 plus unreleased documentation changes.
