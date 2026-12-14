# NAME

kitty.graphics - transmit, place and delete images; parse graphics replies

# SYNOPSIS

    pub fn writeImage(w: *Io.Writer, data: []const u8, t: Transmit) WriteError!void
    pub fn writePlace(w: *Io.Writer, id: u32, p: Placement, mode: passthrough.Mode) Io.Writer.Error!void
    pub fn writePlaceImage(w: *Io.Writer, image: Image, p: Placement, mode: passthrough.Mode) Io.Writer.Error!void
    pub fn writeDelete(w: *Io.Writer, what: Delete, free: bool, quiet: bool, mode: passthrough.Mode) Io.Writer.Error!void
    pub fn writeDeleteAll(w: *Io.Writer, quiet: bool, mode: passthrough.Mode) Io.Writer.Error!void
    pub fn writeDeleteImage(w: *Io.Writer, id: u32, quiet: bool, mode: passthrough.Mode) Io.Writer.Error!void
    pub fn parseReply(apc_body: []const u8) ?Reply
    pub fn parseQueryReply(apc_body: []const u8) ?QueryResult
    pub fn parseQueryReplyFor(apc_body: []const u8, want: u32) ?QueryResult

# DESCRIPTION

Everything for the still-image part of the protocol. All writers encode into
a fixed stack buffer and emit whole escape sequences; nothing is allocated.
Data is split into base64 chunks of at most 4096 characters (see kitty(3)).
With `passthrough = .tmux` every chunk is wrapped separately, so each stays
below tmux's limits and the unwrapped bytes equal the plain encoding (tested).

# TYPES

`Format` (`f=`): `rgb` (24), `rgba` (32), `png` (100).

`Action` (`a=`): `transmit_display` (`T`, default), `transmit` (`t`, store
only), `query` (`q`, decode and report, store nothing). Note the default
`quiet = true` suppresses the reply a `query` exists to obtain; set
`quiet = false` or `report_errors = true`.

`Medium` (`t=`): `direct` (data inside the escape codes), `file` (data given
is a path), `temporary_file` (path; terminal deletes it; must contain
`temporary_file_marker` = `tty-graphics-protocol`), `shared_memory` (data given
is the object name; the terminal unlinks it). For the last three the terminal
must be on the same machine and the *name*, not the content, is what you pass
as `data`. Probe support with `Action.query` first.

`Image`: `.{ .id = n }` or `.{ .number = n }` (`i=` / `I=`). A number names the
newest image with that number; the terminal picks the id and reports it in the
reply (`Reply.id`, `Reply.number`).

`Crop` `{x, y, width, height}` source rectangle in pixels (`x= y= w= h=`).

`Relative` `{image_id, placement_id, columns = 0, rows = 0}` (`P= Q= H= V=`):
position relative to a parent placement; moves and is deleted with it.

`Cell` `{x, y}` screen cell, counted from 1.

Constants: `max_chunk` 4096, `max_keys` 320, `query_id` 31,
`under_background` (a `z` below which pictures also lie under cells that have
their own background colour), `temporary_file_marker`, `query_request`.

# Transmit (writeImage)

| Field | Default | Key | Notes |
|---|---|---|---|
| format | required | `f=` | |
| action | `transmit_display` | `a=` | |
| width, height | 0 | `s= v=` | Required (non-zero) for rgb/rgba; ignored and not sent for png. |
| columns, rows | null | `c= r=` | Display size in cells; one alone keeps aspect ratio. Zero is rejected. |
| id / number | null | `i= I=` | At most one. |
| placement_id | null | `p=` | |
| crop | null | `x y w h` | |
| z | null | `z=` | |
| cell_x, cell_y | 0 | `X= Y=` | Pixel offset inside first cell; sent when non-zero. |
| virtual | false | `U=1` | See kitty-placeholder(3). Not with `relative`. |
| relative | null | `P Q H V` | |
| keep_cursor | false | `C=1` | Default moves the cursor past the image. (Opposite default to `Placement.keep_cursor`.) |
| quiet | true | `q=2` | Suppress all replies. |
| report_errors | false | `q=1` | Overrides `quiet`: failures reported, successes silent. Needs id or number. |
| medium | direct | `t=` | |
| zlib | false | `o=z` | You compress. PNG + zlib needs `size`. |
| size, offset | null | `S= O=` | Bytes to read / start offset for file and shared memory. Kitty 0.45 maps the file, so `offset` must be a multiple of the page size. With zlib+PNG `size` is the uncompressed PNG size. Ghostty 1.3.1 rejects them on a file. |
| drop_alpha | false | | Input is RGBA, send RGB (every fourth byte skipped). Needs `format = .rgb`, direct, no zlib, `data.len % 4 == 0`. |
| passthrough | none | | |

`error.InvalidTransmit` (nothing written) when: both `id` and `number`;
`report_errors` without id/number; `columns` or `rows` zero; `virtual` with
`relative`; empty `data`; rgb/rgba with zero width or height; zlib + PNG
without `size`; `temporary_file` whose data lacks the marker; `drop_alpha`
with any of its conditions unmet.

Control-key order on the wire: `a f [s v] [t] [o] [S] [O] [U p c r x y w h X Y z P Q H V] [i] [I] [C] q m`.

# Placement (writePlace, writePlaceImage)

Same display fields as above (`placement_id columns rows crop z cell_x cell_y
virtual relative`) plus `keep_cursor` (default **true**, `C=1`) and `quiet`
(default true). Emits `a=p`. Does not validate fields (zero `columns` is sent
as is). Place by number with `writePlaceImage(.{ .number = n }, ...)`.

# Delete (writeDelete)

`free = true` uses the uppercase key letter: image data nothing else refers to
is freed too. `free = false`: only placements go; the image can be placed again.

| `Delete` | `d=` | Extra keys | Notes |
|---|---|---|---|
| `.visible` | a | | All placements on screen. |
| `.image{id, placement}` | i | `i p` | |
| `.number{number, placement}` | n | `I p` | |
| `.at_cursor` | c | | |
| `.frames: Image` | f | `i`/`I` | Kitty 0.45.0 removes one frame per command, the first. |
| `.frame{image, number}` | f | `i`/`I r` | Frame numbered from 1; `r=` was observed, not documented upstream. |
| `.cell{x,y}` | p | `x y` | |
| `.cell_z{x,y,z}` | q | `x y z` | |
| `.id_range{first,last}` | r | `x y` | Kitty 0.33. |
| `.column` | x | `x` | |
| `.row` | y | `y` | |
| `.z` | z | `z` | |

Virtual placements are matched only by `image`, `number` and `id_range`.
Ghostty 1.3.1 removed more than named for `cell`, `cell_z`, `at_cursor` and
`id_range`. `writeDeleteAll` = `.visible` + free; `writeDeleteImage` =
`.image` + free.

# REPLIES

`parseReply(body)` takes an APC body (without `ESC _` and `ESC \`), e.g.
`Gi=41,p=2;OK`. Returns null if not starting with `G`, no `;`, or an `i=`,
`I=`, `p=` that is not a decimal u32. `Reply` fields: `id`, `placement`,
`number` (all `?u32`), `ok` (message equals `OK`), `message` (borrowed).
`parseQueryReply(body)` returns `.ok`/`.failed` only if `i=` equals `query_id`;
`parseQueryReplyFor` for another id. `reply.Scanner` extracts the bodies.

# EXAMPLES

Transmit once, place twice, delete:

```zig
try graphics.writeImage(w, png, .{ .format = .png, .action = .transmit, .id = 9 });
try graphics.writePlace(w, 9, .{ .placement_id = 1, .columns = 20 }, .none);
try graphics.writePlace(w, 9, .{ .placement_id = 2, .columns = 10, .z = -1 }, .none);
try graphics.writeDelete(w, .{ .image = .{ .id = 9, .placement = 2 } }, false, true, .none);
try graphics.writeDeleteImage(w, 9, true, .none);
```

Raw pixels from a file the terminal reads itself (same machine):

```zig
try graphics.writeImage(w, "/home/me/pic.rgba", .{ .format = .rgba, .width = 64, .height = 64, .medium = .file });
```

Get an error report:

```zig
try graphics.writeImage(w, png, .{ .format = .png, .id = 5, .quiet = false });
// read the terminal: ESC _ G i=5 ; ENOENT:... ESC \  -> parseReply(body)
```

# DIAGNOSTICS

The reply message is `OK` or a code, a colon and terminal text. Codes used by
the protocol document include `ENOENT`, `EINVAL`, `EBADF` and `ENOPARENT`
(relative placement parent missing); the set is the terminal's. Kitty answers `OK`
to a relative placement made while transmitting even when the parent is
missing; use `writePlaceImage` to get `ENOPARENT`.

# NOTES

With `Transmit.action = .transmit` the display keys are still sent; terminals
ignore them. A zero-sized `data` is rejected, so deleting needs the delete API.

# SEE ALSO

kitty(3), kitty-animation(3), kitty-placeholder(3), kitty-passthrough(3),
kitty-reply(3)
