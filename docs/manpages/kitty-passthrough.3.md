# NAME

kitty.passthrough - wrap control sequences for tmux

# SYNOPSIS

    pub const Mode = enum { none, tmux };
    pub fn write(w: *Io.Writer, mode: Mode, seq: []const u8) Io.Writer.Error!void
    pub fn wrappedLen(seq: []const u8) usize

# DESCRIPTION

tmux drops sequences it does not understand. `.tmux` wraps one complete
sequence as `ESC P tmux ; <seq with every ESC doubled> ESC \`. `.none` writes it
unchanged. `wrappedLen` returns the wrapped size (for buffers); it equals what
`write` emits (tested).

```text
plain:    ESC _ G i=31;OK ESC \
wrapped:  ESC P tmux ; ESC ESC _ G i=31;OK ESC ESC \ ESC \
```

Every public writer takes a `passthrough` mode, applied per escape sequence
(per chunk for images). tmux must allow it: `set -g allow-passthrough on`
(`all` for every pane). The default is off in tmux. The outer terminal's reply
to a wrapped query comes back as ordinary input (tested with tmux 3.6 inside
Kitty 0.45.0). Unicode placeholder cells need no wrapping.

GNU screen has a similar DCS passthrough that is not implemented.

# SEE ALSO

kitty(3), kitty-graphics(3); tmux FAQ "What is the passthrough escape sequence"
