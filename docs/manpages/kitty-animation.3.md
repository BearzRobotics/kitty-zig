# NAME

kitty.animation - animation frames, playback control and composition

# SYNOPSIS

    pub fn writeFrame(w: *Io.Writer, image: Image, data: []const u8, f: Frame) graphics.WriteError!void
    pub fn writeControl(w: *Io.Writer, image: Image, c: Control, mode: passthrough.Mode) Io.Writer.Error!void
    pub fn writeCompose(w: *Io.Writer, image: Image, c: Compose, mode: passthrough.Mode) Io.Writer.Error!void

# DESCRIPTION

Animation per the protocol document (Kitty 0.20; composition 0.22). Frames are
numbered from 1; frame 1 is the image itself as first transmitted. Only Kitty
implements animation among the terminals tried: Ghostty 1.3.1 does not, and
gave no reply for animation commands on a missing image.

```text
 transmit image (frame 1) --> writeFrame (frame 2..n) --> writeControl .state=run
                                  \--> writeCompose (build a frame from others)
```

# Frame (writeFrame, a=f)

| Field | Default | Key | Notes |
|---|---|---|---|
| format | required | `f=` | |
| width, height | 0 | `s= v=` | Required for rgb/rgba; the rectangle sent, may be smaller than the image. |
| x, y | 0 | `x= y=` | Where the rectangle goes in the frame (sent if non-zero). |
| base | null | `c=` | Start from a copy of this frame; null: from `background`. |
| edit | null | `r=` | Change this existing frame instead of adding one. |
| gap | null | `z=` | Milliseconds before next frame; negative: never shown, only a base. Null: terminal default (40 ms). |
| replace | false | `X=1` | Overwrite instead of alpha blend. |
| background | null | `Y=` | RGBA 0xRRGGBBAA of pixels no data covers. |
| medium, zlib, size, offset | direct, false, null, null | as kitty-graphics(3) | |
| quiet / report_errors | true / false | `q=2` / `q=1` | |
| passthrough | none | | |

Same validation as `writeImage` (empty data, zero rgb size, zlib PNG without
`size`, temporary file marker) returns `error.InvalidTransmit`. Every chunk
repeats `a=f` (`a=f,m=0,q=2`), as the protocol requires for frames.

# Control (writeControl, a=a)

| Field | Key | Notes |
|---|---|---|
| state | `s=` | `stop`=1, `run_loading`=2 (wait at last frame for more), `run`=3. |
| current | `c=` | Show this frame now. |
| frame, gap | `r= z=` | Set the gap of frame `frame`. Frame 1 starts with no gap, so an animation including it must set one. |
| loops | `v=` | 1 loops forever; n above 1 loops n-1 times. |
| quiet | `q=2` | Default true. |

# Compose (writeCompose, a=c)

`source` (`r=`) and `destination` (`c=`) frames, optional `width`/`height`
(null: whole image), `source_x/source_y` (`X= Y=`), `x/y` destination corner
(`x= y=`), `replace` (`C=1`). The protocol document contradicts itself on these
keys (prose vs key table); this follows its example, which Kitty 0.45 accepts
(tests/scenes.zig). Kitty gave no reply to composing onto a frame that does not
exist.

# EXAMPLES

```zig
try graphics.writeImage(w, first_png, .{ .format = .png, .id = 3 });
try animation.writeFrame(w, .{ .id = 3 }, second_png, .{ .format = .png, .gap = 100 });
try animation.writeControl(w, .{ .id = 3 }, .{ .frame = 1, .gap = 100 }, .none);
try animation.writeControl(w, .{ .id = 3 }, .{ .state = .run, .loops = 1 }, .none);
```

Delete a single frame: `graphics.writeDelete(w, .{ .frame = .{ .image = .{ .id = 3 }, .number = 2 } }, false, true, .none)`.
Kitty removes one frame per delete command.

# LIMITATIONS

No validation that frame numbers exist; the terminal decides. Not supported by
Ghostty 1.3.1.

# SEE ALSO

kitty(3), kitty-graphics(3)
